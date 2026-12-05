"""Post-hoc per-class logit bias calibration using thai_sam_val.parquet + foodseg103_val (500 imgs).

Never touches thai_sam_test.parquet. Only writes a calibrated checkpoint if thai_sam_val 2:1:1 MAE
improves by >= 0.30 pp without dropping foodseg103_val plate_group_mIoU by > 0.20 pp.

Usage:
    python -u training/calibrate_bias.py models/segformer_b2_v7.pt models/segformer_b2_v7_cal.pt
"""

from __future__ import annotations

import io
import json
import os
import random
import sys
from typing import Dict, List, Tuple

if sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # type: ignore[assignment]

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import numpy as np
import pyarrow.parquet as pq
import torch
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import evaluate as E  # noqa: E402
import train_segformer_v3 as T  # noqa: E402
from backend.nutrition import plate_area  # noqa: E402
from backend.taxonomy import CLASSES_V3  # noqa: E402

NUM_CLASSES = len(CLASSES_V3)
TARGET_CLASSES = [0, 1, 2, 10]  # background, rice, other_starch, liquid
OFFSETS = [round(-0.40 + 0.05 * i, 2) for i in range(17)]


@torch.no_grad()
def cache_thai_val(model, device) -> List[Tuple[np.ndarray, np.ndarray]]:
    rows = pq.read_table(os.path.join(T.CACHE, "thai_sam_val.parquet")).to_pylist()
    out = []
    for r in rows:
        im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
        gt_full = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        pv, _, (nh, nw) = T.preprocess(im, None, False, random.Random(0))
        with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
            seg, _ = model(torch.from_numpy(pv[None]).to(device))
        ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
        logits = seg[0, :, :ch, :cw].float().cpu().numpy().astype(np.float16)
        gt = np.asarray(Image.fromarray(gt_full).resize((cw, ch), Image.NEAREST), dtype=np.uint8)
        out.append((logits, gt))
    return out


@torch.no_grad()
def cache_foodseg_val(model, device, limit: int = 500) -> List[Tuple[np.ndarray, np.ndarray]]:
    out = []
    pf = pq.ParquetFile(T.VAL_FS)
    for batch in pf.iter_batches(batch_size=64, columns=["image", "label"]):
        for r in batch.to_pylist():
            if len(out) >= limit:
                break
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            lbl = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])), dtype=np.uint8)
            if lbl.ndim == 3:
                lbl = lbl[..., 0]
            gt_full = T.FS_LUT[lbl]
            pv, _, (nh, nw) = T.preprocess(im, None, False, random.Random(0))
            with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
                seg, _ = model(torch.from_numpy(pv[None]).to(device))
            ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
            logits = seg[0, :, :ch, :cw].float().cpu().numpy().astype(np.float16)
            gt = np.asarray(Image.fromarray(gt_full).resize((cw, ch), Image.NEAREST), dtype=np.uint8)
            out.append((logits, gt))
        if len(out) >= limit:
            break
    return out


def _apply_bias_and_speck(logits_f16: np.ndarray, bias: np.ndarray) -> np.ndarray:
    lab = (logits_f16.astype(np.float32) + bias[:, None, None]).argmax(0).astype(np.uint8)
    n = lab.size
    for c in range(1, NUM_CLASSES):
        if 0 < np.count_nonzero(lab == c) < 0.003 * n:
            lab[lab == c] = 0
    return lab


def eval_thai_cached(items: List[Tuple[np.ndarray, np.ndarray]], bias: np.ndarray) -> Tuple[float, float]:
    cm = np.zeros((5, 6), dtype=np.int64)
    maes: List[float] = []
    for logits, gt in items:
        lab = _apply_bias_and_speck(logits, bias)
        valid = gt != 255
        g = np.where(valid, E.V3_TO_EVAL[np.minimum(gt, 255)], 255).ravel()
        p = E.V3_TO_EVAL[lab].ravel()
        keep = g != 255
        p = np.where(p == 255, 5, p)
        cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)
        gt_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(gt[valid], minlength=NUM_CLASSES) / max(valid.sum(), 1)) if v > 0}
        pl = lab[valid]
        pr_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(pl, minlength=NUM_CLASSES) / max(pl.size, 1)) if v > 0}
        a_gt, a_pr = plate_area(gt_area)["plate_211"], plate_area(pr_area)["plate_211"]
        if a_gt["score"] is not None:
            e = 200.0 / 3 if a_pr["score"] is None else float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")]))
            maes.append(e)
    d = np.diag(cm[:, :5]).astype(float)
    u = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(u > 0, d / np.maximum(u, 1), np.nan)
    return float(np.mean(maes)), float(np.nanmean(iou)) * 100.0


def eval_fs_cached(items: List[Tuple[np.ndarray, np.ndarray]], bias: np.ndarray) -> float:
    cm = np.zeros((5, 6), dtype=np.int64)
    for logits, gt in items:
        lab = _apply_bias_and_speck(logits, bias)
        g = E.V3_TO_EVAL[gt].ravel()
        p = E.V3_TO_EVAL[lab].ravel()
        keep = g != 255
        p = np.where(p == 255, 5, p)
        cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)
    d = np.diag(cm[:, :5]).astype(float)
    u = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(u > 0, d / np.maximum(u, 1), np.nan)
    return float(np.nanmean(iou)) * 100.0


def main() -> None:
    ckpt_in = sys.argv[1]
    ckpt_out = sys.argv[2]
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    model = T.build_model().to(device).eval()
    model.load_state_dict(torch.load(ckpt_in, map_location="cpu", weights_only=True))

    print("Caching thai_sam_val and foodseg103_val logits...", flush=True)
    th_items = cache_thai_val(model, device)
    fs_items = cache_foodseg_val(model, device, limit=500)

    bias = np.zeros(NUM_CLASSES, dtype=np.float32)
    base_mae, base_th_iou = eval_thai_cached(th_items, bias)
    base_fs_iou = eval_fs_cached(fs_items, bias)
    print(f"Baseline val | thai_val MAE={base_mae:.3f} mIoU={base_th_iou:.2f} | fs_val mIoU={base_fs_iou:.2f}", flush=True)

    best_bias = bias.copy()
    best_mae = base_mae
    best_th_iou = base_th_iou
    best_fs_iou = base_fs_iou

    for _pass in range(2):
        for c in TARGET_CLASSES:
            cand_best = best_bias[c]
            for off in OFFSETS:
                trial = best_bias.copy()
                trial[c] = off
                fs_iou = eval_fs_cached(fs_items, trial)
                if fs_iou < base_fs_iou - 0.20:
                    continue
                mae, th_iou = eval_thai_cached(th_items, trial)
                if mae < best_mae - 1e-4 or (abs(mae - best_mae) <= 1e-4 and th_iou > best_th_iou):
                    best_mae, best_th_iou, best_fs_iou = mae, th_iou, fs_iou
                    cand_best = off
            best_bias[c] = cand_best

    gain = base_mae - best_mae
    res: Dict[str, object] = {
        "base_thai_val_MAE": round(base_mae, 3),
        "base_thai_val_mIoU": round(base_th_iou, 2),
        "base_fs_val_mIoU": round(base_fs_iou, 2),
        "best_thai_val_MAE": round(best_mae, 3),
        "best_thai_val_mIoU": round(best_th_iou, 2),
        "best_fs_val_mIoU": round(best_fs_iou, 2),
        "mae_gain_pp": round(gain, 3),
        "bias_offsets": {CLASSES_V3[i]: round(float(best_bias[i]), 3) for i in range(NUM_CLASSES) if best_bias[i] != 0},
        "applied": bool(gain >= 0.30),
    }
    print(json.dumps(res, ensure_ascii=False, indent=2), flush=True)

    if gain >= 0.30:
        with torch.no_grad():
            model.segformer.decode_head.classifier.bias.add_(torch.from_numpy(best_bias).to(device))
        torch.save(model.state_dict(), ckpt_out)
        print(f"Saved calibrated checkpoint -> {ckpt_out}", flush=True)
    else:
        print("Gain < 0.30 pp; keeping uncalibrated checkpoint.", flush=True)


if __name__ == "__main__":
    main()
