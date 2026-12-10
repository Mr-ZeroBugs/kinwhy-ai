"""Train SegFormer-B2 v8 (10 classes without mixed_dish, ESP32-S3 camera augmentations).

Key improvements over train_segformer_v7.py:
  1. Drops `mixed_dish` -> 10 concrete classes (`CLASSES_V8`).
  2. Warm-starts from `models/segformer_b2_v7.pt` by slicing classifier weights/bias
     with `V3_KEEP_INDICES_FOR_V8`, preserving all backbone + decode + food_head knowledge.
  3. Adds ESP32-S3-CAM VGA JPEG compression (quality 12..40) + mild blur augmentation
     alongside everyday flip, rotation, multi-scale crop, and lighting/color-temp jitter.
  4. Boosts `rice` and `egg` class weights slightly to address v7's main confusion pairs.

Usage:
    python -u training/train_segformer_v8.py train
"""

from __future__ import annotations

import copy
import io
import json
import math
import os
import random
import sys
import time
from typing import Dict, List

if sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # type: ignore[assignment]

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import cv2
import numpy as np
import pyarrow.parquet as pq
import torch
import torch.nn as nn
import torch.nn.functional as F
from PIL import Image, ImageEnhance, ImageFile, ImageFilter
from torch.utils.data import DataLoader, Dataset

ImageFile.LOAD_TRUNCATED_IMAGES = True

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import evaluate as E  # noqa: E402
import train_segformer_v3 as T  # noqa: E402
from backend.nutrition import plate_area  # noqa: E402
from backend.taxonomy import (  # noqa: E402
    CLASSES_V3,
    CLASSES_V8,
    FOODSEG103_TO_V8,
    V3_KEEP_INDICES_FOR_V8,
    V3_TO_V8,
)

CACHE = T.CACHE
MODELS = T.MODELS
INPUT = T.INPUT
CLASSES = CLASSES_V8
NUM_CLASSES = len(CLASSES_V8)
MEAN = T.MEAN
STD = T.STD

TAG = os.environ.get("RUN_TAG", "v8")
TRAIN_DATA = os.environ.get("RUN_DATA", os.path.join(CACHE, "compiled_v8_train.parquet"))
VAL_THAI = os.environ.get("VAL_THAI", os.path.join(CACHE, "thai_sam_val.parquet"))
INIT_CKPT = os.environ.get("INIT_CKPT", os.path.join(MODELS, "segformer_b2_v7.pt"))
CKPT = os.path.join(MODELS, f"segformer_{os.environ.get('SEG_BACKBONE', 'b2')}_{TAG}.pt")
HIST_PATH = os.path.join(MODELS, f"segformer_{os.environ.get('SEG_BACKBONE', 'b2')}_{TAG}_history.json")

# 10 classes -> 6 training loss groups: 0 bg, 1 protein[3,4,5], 2 carb[1,2], 3 veg[6], 4 fruit[7], 5 other[8,9]
CLASS_TO_LOSS_GROUP = np.array([0, 2, 2, 1, 1, 1, 3, 4, 5, 5], dtype=np.int64)
V8_TO_EVAL = np.array([E.class_to_eval_group(n) for n in CLASSES_V8] + [E.IGNORE] * (256 - NUM_CLASSES), dtype=np.int64)

V3_TO_V8_LUT = np.full(256, 255, dtype=np.uint8)
for _i, _v in enumerate(V3_TO_V8):
    V3_TO_V8_LUT[_i] = _v

FS_LUT_V8 = np.zeros(256, dtype=np.uint8)
for _k, _v in FOODSEG103_TO_V8.items():
    FS_LUT_V8[_k] = _v


def build_v8_model() -> nn.Module:
    orig_n = T.NUM_CLASSES
    T.NUM_CLASSES = NUM_CLASSES
    try:
        return T.build_model()
    finally:
        T.NUM_CLASSES = orig_n


def warm_start_model(model: nn.Module, ckpt_path: str) -> None:
    sd = torch.load(ckpt_path, map_location="cpu", weights_only=True)
    target_sd = model.state_dict()
    new_sd: Dict[str, torch.Tensor] = {}
    keep_idx = torch.tensor(V3_KEEP_INDICES_FOR_V8, dtype=torch.long)
    for k, v in sd.items():
        if k not in target_sd:
            continue
        if v.shape == target_sd[k].shape:
            new_sd[k] = v
        elif ("classifier.weight" in k or "classifier.bias" in k) and v.shape[0] == len(CLASSES_V3) and target_sd[k].shape[0] == NUM_CLASSES:
            new_sd[k] = v[keep_idx]
    missing, unexpected = model.load_state_dict(new_sd, strict=False)
    if missing or unexpected:
        raise RuntimeError(f"Warm-start state_dict mismatch: missing={missing}, unexpected={unexpected}")


def preprocess(im: Image.Image, mask: np.ndarray | None, train: bool, rng: random.Random):
    """Aspect-preserving resize + camera/ESP32-S3 augmentations during train; deterministic edge-pad at eval."""
    if train:
        if mask is not None and mask.shape[:2] != (im.height, im.width):
            mask = np.asarray(Image.fromarray(mask).resize(im.size, Image.NEAREST), dtype=np.uint8)
        if rng.random() < 0.5:
            im = im.transpose(Image.FLIP_LEFT_RIGHT)
            mask = np.fliplr(mask).copy() if mask is not None else None
        if rng.random() < 0.25:
            im = im.transpose(Image.FLIP_TOP_BOTTOM)
            mask = np.flipud(mask).copy() if mask is not None else None
        if rng.random() < 0.40:
            angle = rng.uniform(-20.0, 20.0)
            arr_rgb = np.asarray(im, dtype=np.uint8)
            h0, w0 = arr_rgb.shape[:2]
            mat = cv2.getRotationMatrix2D((w0 / 2.0, h0 / 2.0), angle, 1.0)
            arr_rgb = cv2.warpAffine(arr_rgb, mat, (w0, h0), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
            im = Image.fromarray(arr_rgb)
            if mask is not None:
                mask = cv2.warpAffine(mask, mat, (w0, h0), flags=cv2.INTER_NEAREST, borderMode=cv2.BORDER_CONSTANT, borderValue=255)
        if rng.random() < 0.80:
            im = ImageEnhance.Brightness(im).enhance(rng.uniform(0.70, 1.30))
            im = ImageEnhance.Contrast(im).enhance(rng.uniform(0.75, 1.25))
            im = ImageEnhance.Color(im).enhance(rng.uniform(0.75, 1.30))
        if rng.random() < 0.20:
            # Simulate ESP32-S3-CAM VGA JPEG compression (quality 12..40) + optional mild motion blur
            if rng.random() < 0.40:
                im = im.filter(ImageFilter.GaussianBlur(radius=rng.uniform(0.4, 0.9)))
            jb = io.BytesIO()
            im.save(jb, format="JPEG", quality=rng.randint(12, 40))
            im = Image.open(jb).convert("RGB")
        elif rng.random() < 0.15:
            jb = io.BytesIO()
            im.save(jb, format="JPEG", quality=rng.randint(55, 85))
            im = Image.open(jb).convert("RGB")
        target = rng.randint(368, 560)
    else:
        target = INPUT

    w, h = im.size
    s = target / max(w, h)
    nw, nh = max(16, round(w * s)), max(16, round(h * s))
    im_r = im.resize((nw, nh), Image.BILINEAR)
    m_r = np.asarray(Image.fromarray(mask).resize((nw, nh), Image.NEAREST), dtype=np.uint8) if mask is not None else None

    if train and (nw > INPUT or nh > INPUT):
        x0 = rng.randint(0, nw - INPUT) if nw > INPUT else 0
        y0 = rng.randint(0, nh - INPUT) if nh > INPUT else 0
        cw, ch = min(nw, INPUT), min(nh, INPUT)
        im_r = im_r.crop((x0, y0, x0 + cw, y0 + ch))
        if m_r is not None:
            m_r = m_r[y0 : y0 + ch, x0 : x0 + cw]
        nw, nh = cw, ch

    arr = np.asarray(im_r, dtype=np.float32) / 255.0
    if train and rng.random() < 0.50:
        gains = np.array([rng.uniform(0.90, 1.10), rng.uniform(0.90, 1.10), rng.uniform(0.90, 1.10)], dtype=np.float32)
        arr = np.clip(arr * gains[None, None, :], 0.0, 1.0)

    pv = ((arr - MEAN) / STD).transpose(2, 0, 1)
    pv = np.pad(pv, ((0, 0), (0, INPUT - nh), (0, INPUT - nw)), mode="edge")
    m128 = None
    if m_r is not None:
        m_pad = np.pad(m_r, ((0, INPUT - nh), (0, INPUT - nw)), mode="constant", constant_values=255)
        m128 = np.asarray(Image.fromarray(m_pad).resize((128, 128), Image.NEAREST), dtype=np.int64)
    return pv.astype(np.float32), m128, (nh, nw)


class FoodDataset(Dataset):
    def __init__(self, parquet_path: str, num_rows: int, train: bool = True, seed: int = 42) -> None:
        self.parquet_path = parquet_path
        self.num_rows = num_rows
        self.train = train
        self.seed = seed
        self._rows: List[dict] | None = None
        self._rng: random.Random | None = None

    def _get_rows(self) -> List[dict]:
        if self._rows is None:
            self._rows = pq.read_table(self.parquet_path).to_pylist()
        return self._rows

    def _get_rng(self) -> random.Random:
        if self._rng is None:
            self._rng = random.Random(self.seed + (torch.initial_seed() % 1_000_000) + os.getpid())
        return self._rng

    def __len__(self) -> int:
        return self.num_rows

    def __getitem__(self, i: int):
        r = self._get_rows()[i]
        im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
        m = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        pv, m128, _ = preprocess(im, m, self.train, self._get_rng())
        return torch.from_numpy(pv), torch.from_numpy(m128), torch.tensor(float(r["is_food"]))


def _dice_from_probs(probs: torch.Tensor, target: torch.Tensor, num_cls: int) -> torch.Tensor:
    valid = (target != 255).unsqueeze(1).float()
    probs = probs * valid
    oh = F.one_hot(target.clamp(0, num_cls - 1), num_cls).permute(0, 3, 1, 2).float() * valid
    inter = (probs * oh).sum((0, 2, 3))
    den = probs.sum((0, 2, 3)) + oh.sum((0, 2, 3)) + 1e-5
    present = oh.sum((0, 2, 3)) > 0
    d = (2.0 * inter + 1e-5) / den
    return 1.0 - (d[present].mean() if present.any() else d.mean())


def _eval_thai_val(model: nn.Module, device: torch.device, thai_val_rows: List[dict]) -> Dict[str, object]:
    model.eval()
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    maes: List[float] = []
    with torch.no_grad():
        for r in thai_val_rows:
            im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
            gt_v3_full = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
            pv, _, (nh, nw) = preprocess(im, None, False, random.Random(0))
            with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
                seg, _ = model(torch.from_numpy(pv[None]).to(device))
            ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
            lab = seg[0, :, :ch, :cw].argmax(0).cpu().numpy().astype(np.uint8)
            for c in range(1, NUM_CLASSES):
                if 0 < np.count_nonzero(lab == c) < 0.003 * lab.size:
                    lab[lab == c] = 0

            gt_v3 = np.asarray(Image.fromarray(gt_v3_full).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
            valid_v3 = gt_v3 != 255
            g = np.where(valid_v3, E.V3_TO_EVAL[np.minimum(gt_v3, 255)], 255).ravel()
            p = V8_TO_EVAL[lab].ravel()
            keep = g != 255
            p = np.where(p == 255, 5, p)
            cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)

            gt_v8 = V3_TO_V8_LUT[np.minimum(gt_v3, 255)]
            valid_v8 = gt_v8 != 255
            gg, pp = gt_v8.ravel()[valid_v8.ravel()].astype(np.int64), lab.ravel()[valid_v8.ravel()].astype(np.int64)
            cm_cls += np.bincount(gg * NUM_CLASSES + pp, minlength=NUM_CLASSES ** 2).reshape(NUM_CLASSES, NUM_CLASSES)

            gt_area = {
                CLASSES_V3[i]: float(v)
                for i, v in enumerate(np.bincount(gt_v3[valid_v3], minlength=len(CLASSES_V3)) / max(valid_v3.sum(), 1))
                if v > 0
            }
            pl = lab[valid_v3]
            pr_area = {CLASSES_V8[i]: float(v) for i, v in enumerate(np.bincount(pl, minlength=NUM_CLASSES) / max(pl.size, 1)) if v > 0}
            a_gt, a_pr = plate_area(gt_area)["plate_211"], plate_area(pr_area)["plate_211"]
            if a_gt["score"] is not None:
                e = 200.0 / 3 if a_pr["score"] is None else float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")]))
                maes.append(e)

    d = np.diag(cm[:, :5]).astype(float)
    u = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(u > 0, d / np.maximum(u, 1), np.nan)
    ci = E._iou(cm_cls)
    return {
        "n": len(thai_val_rows),
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "core4_mIoU": round(float(np.nanmean(iou[:4])) * 100, 2),
        "plate_group_IoU": {E.EVAL_GROUPS[i]: (None if np.isnan(iou[i]) else round(float(iou[i]) * 100, 2)) for i in range(5)},
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2),
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
    }


def _eval_foodseg_and_nonfood(model: nn.Module, device: torch.device, limit: int = 500) -> Dict[str, object]:
    model.eval()
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    n = food_ok = 0
    with torch.no_grad():
        pf = pq.ParquetFile(T.VAL_FS)
        for batch in pf.iter_batches(batch_size=64, columns=["image", "label"]):
            for r in batch.to_pylist():
                if n >= limit:
                    break
                im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
                lbl = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])), dtype=np.uint8)
                if lbl.ndim == 3:
                    lbl = lbl[..., 0]
                gt = FS_LUT_V8[lbl]
                pv, _, (nh, nw) = preprocess(im, None, False, random.Random(0))
                with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
                    seg, food = model(torch.from_numpy(pv[None]).to(device))
                food_ok += int(torch.sigmoid(food[0, 0]).item() >= 0.5)
                ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
                lab = seg[0, :, :ch, :cw].argmax(0).cpu().numpy().astype(np.uint8)
                gt_s = np.asarray(Image.fromarray(gt).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
                g = V8_TO_EVAL[gt_s].ravel()
                p = V8_TO_EVAL[lab].ravel()
                keep = g != 255
                p = np.where(p == 255, 5, p)
                cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)
                valid = gt_s != 255
                gg, pp = gt_s.ravel()[valid.ravel()].astype(np.int64), lab.ravel()[valid.ravel()].astype(np.int64)
                cm_cls += np.bincount(gg * NUM_CLASSES + pp, minlength=NUM_CLASSES ** 2).reshape(NUM_CLASSES, NUM_CLASSES)
                n += 1
            if n >= limit:
                break

        ids = set(json.load(open(os.path.join(CACHE, "tiny_nonfood_ids.json")))["non_food_ids"])
        t_rows = pq.ParquetFile(T.TINY).read_row_group(0).to_pylist()
        nf_ok = nf_n = 0
        for i, r in enumerate(t_rows):
            if i % 5 != 0 or int(r["label"]) not in ids:
                continue
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            pv, _, _ = preprocess(im, None, False, random.Random(0))
            with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
                _, food = model(torch.from_numpy(pv[None]).to(device))
            nf_ok += int(torch.sigmoid(food[0, 0]).item() < 0.5)
            nf_n += 1
            if nf_n >= 300:
                break

    d = np.diag(cm[:, :5]).astype(float)
    u = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(u > 0, d / np.maximum(u, 1), np.nan)
    ci = E._iou(cm_cls)
    return {
        "n_val": n,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
        "food_recall": round(food_ok / max(n, 1) * 100, 1),
        "nonfood_reject": round(nf_ok / max(nf_n, 1) * 100, 1),
    }


def _update_ema(ema_model: nn.Module, model: nn.Module, decay: float = 0.996) -> None:
    with torch.no_grad():
        for p_ema, p in zip(ema_model.parameters(), model.parameters()):
            p_ema.mul_(decay).add_(p, alpha=1.0 - decay)
        for b_ema, b in zip(ema_model.buffers(), model.buffers()):
            b_ema.copy_(b)


def _val_score(th: Dict[str, object], fs: Dict[str, object]) -> float:
    return (
        0.30 * float(th["plate_group_mIoU"])
        + 0.25 * float(th["class_mIoU"])
        - 1.25 * float(th["ratio_211_MAE_pp"])
        + 0.25 * float(fs["plate_group_mIoU"])
        + 0.20 * float(fs["class_mIoU"])
    )


def train() -> None:
    epochs = int(os.environ.get("EPOCHS", "6"))
    batch_size = int(os.environ.get("BATCH_SIZE", "4"))
    grad_accum = int(os.environ.get("GRAD_ACCUM", "3"))
    num_workers = int(os.environ.get("NUM_WORKERS", "2"))

    os.makedirs(MODELS, exist_ok=True)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    num_rows = pq.read_metadata(TRAIN_DATA).num_rows
    thai_val_rows = pq.read_table(VAL_THAI).to_pylist()
    print(f"v8 (10 classes) Training rows: {num_rows}, Thai val rows: {len(thai_val_rows)}, bs={batch_size}x{grad_accum}, workers={num_workers}, epochs={epochs}", flush=True)

    ds = FoodDataset(TRAIN_DATA, num_rows, train=True, seed=42)

    def _make_loader(nw: int) -> DataLoader:
        kw = dict(batch_size=batch_size, shuffle=True, drop_last=True, pin_memory=device.type == "cuda")
        if nw > 0:
            return DataLoader(ds, num_workers=nw, persistent_workers=True, **kw)
        return DataLoader(ds, num_workers=0, **kw)

    loader = _make_loader(num_workers)

    model = build_v8_model().to(device)
    if INIT_CKPT and os.path.exists(INIT_CKPT):
        warm_start_model(model, INIT_CKPT)
        print(f"Warm-started 10-class model from {INIT_CKPT}", flush=True)
    ema_model = copy.deepcopy(model).to(device).eval()
    for p in ema_model.parameters():
        p.requires_grad_(False)

    backbone = list(model.segformer.segformer.parameters())
    heads = list(model.segformer.decode_head.parameters()) + list(model.food_head.parameters())
    opt = torch.optim.AdamW([{"params": backbone, "lr": 2.5e-5}, {"params": heads, "lr": 1.6e-4}], weight_decay=0.02)
    total = epochs * math.ceil(len(loader) / grad_accum)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=[2.5e-5, 1.6e-4], total_steps=total, pct_start=0.08)
    scaler = torch.amp.GradScaler("cuda", enabled=device.type == "cuda")

    # bg, rice, other_starch, animal_protein, egg, plant_protein, vegetable, fruit, sweets, liquid
    weights = torch.tensor([0.55, 1.40, 1.35, 1.00, 1.50, 1.70, 1.00, 1.20, 1.20, 1.25], device=device)
    ce = nn.CrossEntropyLoss(weight=weights, ignore_index=255, label_smoothing=0.03)
    bce = nn.BCEWithLogitsLoss()

    g_lut = torch.tensor(CLASS_TO_LOSS_GROUP, dtype=torch.long, device=device)

    best = -1e9
    history: List[dict] = []

    init_th = _eval_thai_val(model, device, thai_val_rows)
    init_fs = _eval_foodseg_and_nonfood(model, device, limit=500)
    init_score = _val_score(init_th, init_fs)
    history.append({"epoch": 0, "init": {"thai_val": init_th, "fs_val": init_fs, "score": round(init_score, 3)}})
    print(
        f"[epoch 0] INIT score={init_score:.2f} (pg={init_th['plate_group_mIoU']} cls={init_th['class_mIoU']} core4={init_th['core4_mIoU']} MAE={init_th['ratio_211_MAE_pp']}, fs={init_fs['plate_group_mIoU']}, nf={init_fs['nonfood_reject']})",
        flush=True,
    )
    if device.type == "cuda":
        torch.cuda.empty_cache()

    for ep in range(1, epochs + 1):
        model.train()
        t0 = time.perf_counter()
        run = 0.0
        opt.zero_grad(set_to_none=True)
        try:
            loader_iter = iter(loader)
        except Exception as exc:
            print(f"DataLoader num_workers={num_workers} failed ({exc}); falling back to num_workers=0", flush=True)
            num_workers = 0
            loader = _make_loader(0)
            loader_iter = iter(loader)
        for step, (pv, m, food) in enumerate(loader_iter, 1):
            pv, m, food = pv.to(device, non_blocking=True), m.to(device, non_blocking=True), food.to(device, non_blocking=True)
            with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
                seg, fl = model(pv)
            seg_f = seg.float()
            probs = torch.softmax(seg_f, dim=1)
            # Group probs (0 bg[0], 1 protein[3,4,5], 2 carb[1,2], 3 veg[6], 4 fruit[7], 5 other[8,9])
            grp_probs = torch.stack([
                probs[:, 0],
                probs[:, 3] + probs[:, 4] + probs[:, 5],
                probs[:, 1] + probs[:, 2],
                probs[:, 6],
                probs[:, 7],
                probs[:, 8] + probs[:, 9],
            ], dim=1)
            grp_target = torch.where(m == 255, 255, g_lut[m.clamp(0, NUM_CLASSES - 1)])
            grp_nll = F.nll_loss(torch.log(grp_probs.clamp_min(1e-6)), grp_target, ignore_index=255)
            grp_dice = _dice_from_probs(grp_probs, grp_target, 6)
            loss = (
                ce(seg_f, m)
                + 0.5 * _dice_from_probs(probs, m, NUM_CLASSES)
                + 0.4 * (grp_nll + grp_dice)
                + 0.4 * bce(fl.squeeze(1).float(), food)
            )
            scaler.scale(loss / grad_accum).backward()
            run += float(loss.item())
            if step % grad_accum == 0 or step == len(loader):
                scaler.unscale_(opt)
                torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
                scaler.step(opt)
                scaler.update()
                _update_ema(ema_model, model, decay=0.996)
                if sched.last_epoch + 1 < total:
                    sched.step()
                opt.zero_grad(set_to_none=True)
            if step % 300 == 0 or step == len(loader):
                vram = f" vram={torch.cuda.max_memory_allocated() / 1e9:.2f}GB" if (ep == 1 and step == 300 and device.type == "cuda") else ""
                print(f"  ep {ep} [{step}/{len(loader)}] loss {run / step:.4f} ({time.perf_counter() - t0:.0f}s){vram}", flush=True)

        raw_th = _eval_thai_val(model, device, thai_val_rows)
        raw_fs = _eval_foodseg_and_nonfood(model, device, limit=500)
        raw_score = _val_score(raw_th, raw_fs)

        ema_th = _eval_thai_val(ema_model, device, thai_val_rows)
        ema_fs = _eval_foodseg_and_nonfood(ema_model, device, limit=500)
        ema_score = _val_score(ema_th, ema_fs)

        ep_rec = {
            "epoch": ep,
            "train_loss": round(run / max(len(loader), 1), 4),
            "raw": {"thai_val": raw_th, "fs_val": raw_fs, "score": round(raw_score, 3)},
            "ema": {"thai_val": ema_th, "fs_val": ema_fs, "score": round(ema_score, 3)},
        }
        history.append(ep_rec)
        print(
            f"[epoch {ep}] RAW score={raw_score:.2f} (pg={raw_th['plate_group_mIoU']} cls={raw_th['class_mIoU']} core4={raw_th['core4_mIoU']} MAE={raw_th['ratio_211_MAE_pp']}, fs={raw_fs['plate_group_mIoU']}, nf={raw_fs['nonfood_reject']})"
            f" | EMA score={ema_score:.2f} (pg={ema_th['plate_group_mIoU']} cls={ema_th['class_mIoU']} core4={ema_th['core4_mIoU']} MAE={ema_th['ratio_211_MAE_pp']}, fs={ema_fs['plate_group_mIoU']}, nf={ema_fs['nonfood_reject']})",
            flush=True,
        )

        # Prefer smooth EMA whenever it clears the 99% non-food gate; fallback to raw only if EMA fails it.
        if float(ema_fs["nonfood_reject"]) >= 99.0:
            candidates = [(ema_score, "ema", ema_model)]
        elif float(raw_fs["nonfood_reject"]) >= 99.0:
            candidates = [(raw_score, "raw", model)]
        else:
            candidates = []
        if candidates:
            win_score, win_kind, win_m = candidates[0]
            if win_score > best:
                best = win_score
                torch.save(win_m.state_dict(), CKPT)
                print(f"  saved best ({win_kind}, score={best:.3f}) -> {CKPT}", flush=True)
        else:
            print(f"  WARNING: nonfood_reject < 99% on both raw and ema at epoch {ep}; skipped checkpoint save", flush=True)

        with open(HIST_PATH, "w", encoding="utf-8") as f:
            json.dump(history, f, ensure_ascii=False, indent=2)
        if device.type == "cuda":
            torch.cuda.empty_cache()

    last_ema_ckpt = os.path.join(MODELS, f"segformer_{os.environ.get('SEG_BACKBONE', 'b2')}_{TAG}_last_ema.pt")
    torch.save(ema_model.state_dict(), last_ema_ckpt)
    print(f"Saved final EMA checkpoint -> {last_ema_ckpt}", flush=True)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "train"
    if cmd == "train":
        train()
    else:
        raise SystemExit(f"Unknown command: {cmd}")
