"""Train SegFormer-B5 (640x640) 10-class Teacher on Vast.ai GPU (or compatible CUDA host).

Zero `onnxruntime` dependency; pure PyTorch + Transformers + PyArrow.
Trains on `datasets_cache/compiled_v8_train.parquet` (10 classes without `mixed_dish`),
validates every epoch using EMA weights on `thai_sam_val.parquet`, `foodseg103_val.parquet`,
and `tiny_imagenet_val.parquet`, then runs full GPU evaluation on both best & final EMA checkpoints.

Usage:
    python -u training/train_segformer_b5_teacher.py check
    python -u training/train_segformer_b5_teacher.py train
    python -u training/train_segformer_b5_teacher.py eval models/segformer_b5_v8_teacher.pt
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
from typing import Dict, List, Optional, Tuple

if os.name == "nt" and sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # broken torchvision wheel workaround on Windows

os.environ.setdefault("HF_HUB_OFFLINE", "0")

import cv2
import numpy as np
import pyarrow.parquet as pq
import torch
import torch.nn as nn
import torch.nn.functional as F
from PIL import Image, ImageEnhance, ImageFile, ImageFilter
from torch.utils.data import DataLoader, Dataset
from transformers import AutoModelForSemanticSegmentation

ImageFile.LOAD_TRUNCATED_IMAGES = True

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

from backend.nutrition import MIN_FOOD_COVERAGE, plate_area  # noqa: E402
from backend.taxonomy import (  # noqa: E402
    CLASSES_V3,
    CLASSES_V8,
    CLASS_TO_GROUP_SPLIT,
    FOODSEG103_TO_V3,
    FOODSEG103_TO_V8,
    V3_TO_V8,
)

CACHE = os.path.join(ROOT, "datasets_cache")
MODELS = os.path.join(ROOT, "models")

MODEL_ID = os.environ.get("MODEL_ID", "nvidia/segformer-b5-finetuned-ade-640-640")
TAG = os.environ.get("RUN_TAG", "v8_teacher")
INPUT = int(os.environ.get("INPUT_SIZE", "640"))
OUTPUT_STRIDE = 4
MASK_SIZE = INPUT // OUTPUT_STRIDE

TRAIN_DATA = os.environ.get("RUN_DATA", os.path.join(CACHE, "compiled_v8_train.parquet"))
VAL_THAI = os.environ.get("VAL_THAI", os.path.join(CACHE, "thai_sam_val.parquet"))
VAL_FS = os.path.join(CACHE, "foodseg103_val.parquet")
TINY = os.path.join(CACHE, "tiny_imagenet_val.parquet")
TINY_IDS = os.path.join(CACHE, "tiny_nonfood_ids.json")

CKPT = os.path.join(MODELS, f"segformer_b5_{TAG}.pt")
LAST_EMA_CKPT = os.path.join(MODELS, f"segformer_b5_{TAG}_last_ema.pt")
HIST_PATH = os.path.join(MODELS, f"segformer_b5_{TAG}_history.json")

CLASSES = CLASSES_V8
NUM_CLASSES = len(CLASSES_V8)
MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)

EVAL_GROUPS = ["background", "protein", "carb", "veg", "fruit"]
_PRIMARY = {"g1_protein": 1, "g2_carb": 2, "g3_veg": 3, "g4_fruit": 4}
IGNORE = 255

DAILY_THAI_DISHES = {
    "PhatKaphrao", "KaoManGai", "KaoMooDang", "KhaoMooTodGratiem", "StewedPorkLeg",
    "KaiJeowMooSaap", "KaiThoon", "KhaoMokGai", "KkaoKlukKaphi", "Joke",
    "PadThai", "KuayTeowReua", "KuayJab", "Yentafo", "PorkStickyNoodles",
    "Suki", "YamWoonSen", "KhanomJeenNamYaKati", "Somtam", "LarbMoo",
    "NamTokMoo", "GaiYang", "FriedChicken", "KorMooYang", "PadPakBung",
    "PadPakRuamMit", "FriedKale", "PadYordMala", "GaengJued", "GaengKeawWan",
    "TomYumGoong", "TomKhaGai", "MassamanGai", "EggsStewed", "BitterMelonSoup",
    "KuaKling", "SonInLawEggs",
}

# 10 classes -> 6 training loss groups: 0 bg, 1 protein[3,4,5], 2 carb[1,2], 3 veg[6], 4 fruit[7], 5 other[8,9]
CLASS_TO_LOSS_GROUP = np.array([0, 2, 2, 1, 1, 1, 3, 4, 5, 5], dtype=np.int64)


def class_to_eval_group(name: str) -> int:
    if name == "background":
        return 0
    if name in ("mixed_dish", "fried_rice", "sweets", "liquid"):
        return IGNORE
    split = CLASS_TO_GROUP_SPLIT[name]
    return _PRIMARY[max(split, key=split.get)]


V3_TO_EVAL = np.array([class_to_eval_group(n) for n in CLASSES_V3] + [IGNORE] * (256 - len(CLASSES_V3)), dtype=np.int64)
V8_TO_EVAL = np.array([class_to_eval_group(n) for n in CLASSES_V8] + [IGNORE] * (256 - NUM_CLASSES), dtype=np.int64)

V3_TO_V8_LUT = np.full(256, IGNORE, dtype=np.uint8)
for _i, _v in enumerate(V3_TO_V8):
    V3_TO_V8_LUT[_i] = _v

FS_LUT_V3 = np.zeros(256, dtype=np.uint8)
for _k, _v in FOODSEG103_TO_V3.items():
    FS_LUT_V3[_k] = _v

FS_LUT_V8 = np.zeros(256, dtype=np.uint8)
for _k, _v in FOODSEG103_TO_V8.items():
    FS_LUT_V8[_k] = _v


class FoodSegB5(nn.Module):
    """SegFormer-B5 semantic segmenter + pooled image-level food/non-food classifier."""

    def __init__(self, model_id: str = MODEL_ID, grad_ckpt: bool = False) -> None:
        super().__init__()
        self.segformer = AutoModelForSemanticSegmentation.from_pretrained(
            model_id,
            num_labels=NUM_CLASSES,
            ignore_mismatched_sizes=True,
        )
        if grad_ckpt and hasattr(self.segformer, "gradient_checkpointing_enable"):
            self.segformer.gradient_checkpointing_enable()
        hid = int(self.segformer.config.hidden_sizes[-1])
        self.food_head = nn.Sequential(
            nn.Linear(hid * 2, 256),
            nn.LayerNorm(256),
            nn.SiLU(),
            nn.Dropout(0.2),
            nn.Linear(256, 1),
        )

    def forward(self, pixel_values: torch.Tensor) -> Tuple[torch.Tensor, torch.Tensor]:
        out = self.segformer(pixel_values=pixel_values, output_hidden_states=True)
        feat = out.hidden_states[-1]
        pooled = torch.cat([feat.mean(dim=(2, 3)), feat.amax(dim=(2, 3))], dim=1)
        return out.logits, self.food_head(pooled)


def build_b5_model(grad_ckpt: bool = False) -> FoodSegB5:
    return FoodSegB5(model_id=MODEL_ID, grad_ckpt=grad_ckpt)


def preprocess(im: Image.Image, mask: Optional[np.ndarray], train: bool, rng: random.Random):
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
            if rng.random() < 0.40:
                im = im.filter(ImageFilter.GaussianBlur(radius=rng.uniform(0.4, 0.9)))
            jb = io.BytesIO()
            im.save(jb, format="JPEG", quality=rng.randint(12, 40))
            im = Image.open(jb).convert("RGB")
        elif rng.random() < 0.15:
            jb = io.BytesIO()
            im.save(jb, format="JPEG", quality=rng.randint(55, 85))
            im = Image.open(jb).convert("RGB")
        target = rng.randint(round(INPUT * 0.72), round(INPUT * 1.12))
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
    m_out = None
    if m_r is not None:
        m_pad = np.pad(m_r, ((0, INPUT - nh), (0, INPUT - nw)), mode="constant", constant_values=255)
        m_out = np.asarray(Image.fromarray(m_pad).resize((MASK_SIZE, MASK_SIZE), Image.NEAREST), dtype=np.int64)
    return pv.astype(np.float32), m_out, (nh, nw)


class FoodDataset(Dataset):
    """Lazy-loading PyArrow parquet dataset for SegFormer-B5 training."""

    def __init__(self, parquet_path: str, num_rows: int, train: bool = True, seed: int = 42) -> None:
        self.parquet_path = parquet_path
        self.num_rows = num_rows
        self.train = train
        self.seed = seed
        self._rows: Optional[List[dict]] = None
        self._rng: Optional[random.Random] = None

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
        pv, m_out, _ = preprocess(im, m, self.train, self._get_rng())
        return torch.from_numpy(pv), torch.from_numpy(m_out), torch.tensor(float(r["is_food"]))


def _iou(cm: np.ndarray) -> np.ndarray:
    d = np.diag(cm).astype(float)
    u = cm.sum(0) + cm.sum(1) - d
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.where(u > 0, d / u, np.nan)


def _dice_from_probs(probs: torch.Tensor, target: torch.Tensor, num_cls: int) -> torch.Tensor:
    valid = (target != 255).unsqueeze(1).float()
    probs = probs * valid
    oh = F.one_hot(target.clamp(0, num_cls - 1), num_cls).permute(0, 3, 1, 2).float() * valid
    inter = (probs * oh).sum((0, 2, 3))
    den = probs.sum((0, 2, 3)) + oh.sum((0, 2, 3)) + 1e-5
    present = oh.sum((0, 2, 3)) > 0
    d = (2.0 * inter + 1e-5) / den
    return 1.0 - (d[present].mean() if present.any() else d.mean())


def _val_score(th: Dict[str, object], fs: Dict[str, object]) -> float:
    return (
        0.30 * float(th["plate_group_mIoU"])
        + 0.25 * float(th["class_mIoU"])
        - 1.25 * float(th["ratio_211_MAE_pp"])
        + 0.25 * float(fs["plate_group_mIoU"])
        + 0.20 * float(fs["class_mIoU"])
    )


def _update_ema(ema_model: nn.Module, model: nn.Module, decay: float = 0.996) -> None:
    with torch.no_grad():
        for p_ema, p in zip(ema_model.parameters(), model.parameters()):
            p_ema.mul_(decay).add_(p, alpha=1.0 - decay)
        for b_ema, b in zip(ema_model.buffers(), model.buffers()):
            b_ema.copy_(b)


@torch.no_grad()
def _predict_item(
    model: nn.Module,
    device: torch.device,
    amp_dtype: torch.dtype,
    im: Image.Image,
    use_tta: bool = False,
) -> Tuple[np.ndarray, float]:
    def _one(src: Image.Image) -> Tuple[torch.Tensor, float]:
        pv, _, (nh, nw) = preprocess(src, None, False, random.Random(0))
        x = torch.from_numpy(pv[None]).to(device)
        with torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
            seg, fl = model(x)
        ch, cw = max(1, round(nh / OUTPUT_STRIDE)), max(1, round(nw / OUTPUT_STRIDE))
        return seg[0, :, :ch, :cw].float(), float(fl[0, 0].item())

    logits, food_raw = _one(im)
    if use_tta:
        logits_f, food_f = _one(im.transpose(Image.FLIP_LEFT_RIGHT))
        logits = (logits + torch.flip(logits_f, dims=[2])) * 0.5
        food_raw = (food_raw + food_f) * 0.5
    lab = logits.argmax(0).cpu().numpy().astype(np.uint8)
    for c in range(1, NUM_CLASSES):
        if 0 < np.count_nonzero(lab == c) < 0.003 * lab.size:
            lab[lab == c] = 0
    food_prob = float(1.0 / (1.0 + math.exp(-max(-30.0, min(30.0, food_raw)))))
    return lab, food_prob


def _eval_thai_val(
    model: nn.Module,
    device: torch.device,
    amp_dtype: torch.dtype,
    thai_val_rows: List[dict],
) -> Dict[str, object]:
    model.eval()
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    maes: List[float] = []
    for r in thai_val_rows:
        im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
        gt_v3_full = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        lab, _ = _predict_item(model, device, amp_dtype, im, use_tta=False)
        gt_v3 = np.asarray(Image.fromarray(gt_v3_full).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
        valid_v3 = gt_v3 != 255
        g = np.where(valid_v3, V3_TO_EVAL[np.minimum(gt_v3, 255)], 255).ravel()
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
    ci = _iou(cm_cls)
    return {
        "n": len(thai_val_rows),
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "core4_mIoU": round(float(np.nanmean(iou[:4])) * 100, 2),
        "plate_group_IoU": {EVAL_GROUPS[i]: (None if np.isnan(iou[i]) else round(float(iou[i]) * 100, 2)) for i in range(5)},
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2),
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
    }


def _eval_foodseg_and_nonfood(
    model: nn.Module,
    device: torch.device,
    amp_dtype: torch.dtype,
    limit: int = 500,
) -> Dict[str, object]:
    model.eval()
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    n = food_ok = 0
    pf = pq.ParquetFile(VAL_FS)
    for batch in pf.iter_batches(batch_size=64, columns=["image", "label"]):
        for r in batch.to_pylist():
            if n >= limit:
                break
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            lbl = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])), dtype=np.uint8)
            if lbl.ndim == 3:
                lbl = lbl[..., 0]
            gt = FS_LUT_V8[lbl]
            lab, fp = _predict_item(model, device, amp_dtype, im, use_tta=False)
            food_ok += int(fp >= 0.5)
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

    ids = set(json.load(open(TINY_IDS))["non_food_ids"])
    t_rows = pq.ParquetFile(TINY).read_row_group(0).to_pylist()
    nf_ok = nf_n = 0
    for i, r in enumerate(t_rows):
        if i % 5 != 0 or int(r["label"]) not in ids:
            continue
        im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
        _, fp = _predict_item(model, device, amp_dtype, im, use_tta=False)
        nf_ok += int(fp < 0.5)
        nf_n += 1
        if nf_n >= 300:
            break

    d = np.diag(cm[:, :5]).astype(float)
    u = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(u > 0, d / np.maximum(u, 1), np.nan)
    ci = _iou(cm_cls)
    return {
        "n_val": n,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
        "food_recall": round(food_ok / max(n, 1) * 100, 1),
        "nonfood_reject": round(nf_ok / max(nf_n, 1) * 100, 1),
    }


def _eval_masked_parquet(
    model: nn.Module,
    device: torch.device,
    amp_dtype: torch.dtype,
    path: str,
    filter_dishes: Optional[set[str]] = None,
    use_tta: bool = False,
    _cached: Optional[list] = None,
) -> Dict[str, object]:
    if not os.path.exists(path):
        return {}
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    maes: List[float] = []
    per_dish: Dict[str, List[float]] = {}
    n_rows = 0

    if _cached is not None and len(_cached) > 0:
        entries = _cached
    else:
        entries = []
        for r in pq.read_table(path).to_pylist():
            im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
            gt_full = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
            lab, _ = _predict_item(model, device, amp_dtype, im, use_tta=use_tta)
            entries.append((r["dish"], gt_full, lab))
        if _cached is not None:
            _cached.extend(entries)

    for dish, gt_full, lab in entries:
        if filter_dishes is not None and dish not in filter_dishes:
            continue
        n_rows += 1
        gt = np.asarray(Image.fromarray(gt_full).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
        valid = gt != IGNORE
        g = np.where(valid, V3_TO_EVAL[np.minimum(gt, 255)], IGNORE).ravel()
        p = V8_TO_EVAL[lab].ravel()
        keep = g != IGNORE
        p = np.where(p == IGNORE, 5, p)
        cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)

        gt_cls = V3_TO_V8_LUT[np.minimum(gt, 255)]
        valid_cls = gt_cls != IGNORE
        gg, pp = gt_cls.ravel()[valid_cls.ravel()].astype(np.int64), lab.ravel()[valid_cls.ravel()].astype(np.int64)
        cm_cls += np.bincount(gg * NUM_CLASSES + pp, minlength=NUM_CLASSES ** 2).reshape(NUM_CLASSES, NUM_CLASSES)

        gt_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(gt[valid], minlength=len(CLASSES_V3)) / max(valid.sum(), 1)) if v > 0}
        pl = lab[valid]
        pr_area = {CLASSES_V8[i]: float(v) for i, v in enumerate(np.bincount(pl, minlength=NUM_CLASSES) / max(pl.size, 1)) if v > 0}
        a_gt, a_pr = plate_area(gt_area)["plate_211"], plate_area(pr_area)["plate_211"]
        if a_gt["score"] is not None:
            e = 100.0 / 3 * 2 if a_pr["score"] is None else float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")]))
            maes.append(e)
            per_dish.setdefault(dish, []).append(e)

    d = np.diag(cm[:, :5]).astype(float)
    union = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(union > 0, d / np.maximum(union, 1), np.nan)
    ci = _iou(cm_cls)
    return {
        "n": n_rows,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "plate_group_IoU": {EVAL_GROUPS[i]: (None if np.isnan(iou[i]) else round(float(iou[i]) * 100, 2)) for i in range(5)},
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2) if maes else None,
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2) if maes else None,
        "worst_dishes_211_MAE": dict(sorted(((k, round(float(np.mean(v)), 1)) for k, v in per_dish.items()), key=lambda x: -x[1])[:8]),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
        "class_IoU": {CLASSES_V8[i]: (None if np.isnan(ci[i]) else round(float(ci[i]) * 100, 2)) for i in range(NUM_CLASSES)},
    }


def _eval_foodseg_full(model: nn.Module, device: torch.device, amp_dtype: torch.dtype, use_tta: bool = False) -> Dict[str, object]:
    if not os.path.exists(VAL_FS):
        return {}
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((NUM_CLASSES, NUM_CLASSES), dtype=np.int64)
    maes: List[float] = []
    n = 0
    for batch in pq.ParquetFile(VAL_FS).iter_batches(batch_size=32, columns=["image", "label"]):
        for r in batch.to_pylist():
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            gt_raw = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])), dtype=np.uint8)
            if gt_raw.ndim == 3:
                gt_raw = gt_raw[..., 0]
            lab, _ = _predict_item(model, device, amp_dtype, im, use_tta=use_tta)
            gt_v3 = np.asarray(Image.fromarray(FS_LUT_V3[gt_raw]).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
            g = V3_TO_EVAL[gt_v3].ravel()
            p = V8_TO_EVAL[lab].ravel()
            keep = g != IGNORE
            p = np.where(p == IGNORE, 5, p)
            cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)

            gt_cls = V3_TO_V8_LUT[gt_v3]
            valid_cls = gt_cls != IGNORE
            gg, pp = gt_cls.ravel()[valid_cls.ravel()].astype(np.int64), lab.ravel()[valid_cls.ravel()].astype(np.int64)
            cm_cls += np.bincount(gg * NUM_CLASSES + pp, minlength=NUM_CLASSES ** 2).reshape(NUM_CLASSES, NUM_CLASSES)

            gt_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(gt_v3.ravel(), minlength=len(CLASSES_V3)) / gt_v3.size) if v > 0}
            pr_cnt = np.bincount(lab.ravel(), minlength=NUM_CLASSES) / lab.size
            pr_area = {CLASSES_V8[i]: float(v) for i, v in enumerate(pr_cnt) if v > 0}
            a_gt, a_pr = plate_area(gt_area)["plate_211"], plate_area(pr_area)["plate_211"]
            if a_gt["score"] is not None:
                e = 100.0 / 3 * 2 if a_pr["score"] is None else float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")]))
                maes.append(e)
            n += 1

    d = np.diag(cm[:, :5]).astype(float)
    union = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(union > 0, d / np.maximum(union, 1), np.nan)
    ci = _iou(cm_cls)
    return {
        "n": n,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "plate_group_IoU": {EVAL_GROUPS[i]: (None if np.isnan(iou[i]) else round(float(iou[i]) * 100, 2)) for i in range(5)},
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2),
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2),
        "class_mIoU": round(float(np.nanmean(ci)) * 100, 2),
        "class_IoU": {CLASSES_V8[i]: (None if np.isnan(ci[i]) else round(float(ci[i]) * 100, 2)) for i in range(NUM_CLASSES)},
    }


def _eval_uec(model: nn.Module, device: torch.device, amp_dtype: torch.dtype, use_tta: bool = False) -> Dict[str, object]:
    uec_path = os.path.join(CACHE, "uecfoodpix_val.parquet")
    if not os.path.exists(uec_path):
        return {}
    inter = union = n = 0
    for batch in pq.ParquetFile(uec_path).iter_batches(batch_size=32):
        for r in batch.to_pylist():
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            gt = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])).convert("RGB"), dtype=np.uint8)[..., 0] > 0
            lab, _ = _predict_item(model, device, amp_dtype, im, use_tta=use_tta)
            gt = np.asarray(Image.fromarray(gt.astype(np.uint8)).resize(lab.shape[::-1], Image.NEAREST), dtype=bool)
            pr = lab > 0
            inter += int(np.count_nonzero(gt & pr))
            union += int(np.count_nonzero(gt | pr))
            n += 1
    return {"n": n, "food_IoU": round(inter / max(union, 1) * 100, 2)}


def _eval_nonfood(model: nn.Module, device: torch.device, amp_dtype: torch.dtype, use_tta: bool = False) -> Dict[str, object]:
    if not (os.path.exists(TINY) and os.path.exists(TINY_IDS)):
        return {}
    ids = set(json.load(open(TINY_IDS))["non_food_ids"])
    rows = pq.ParquetFile(TINY).read_row_group(0).to_pylist()
    ok = n = 0
    for i, r in enumerate(rows):
        if i % 5 != 0 or int(r["label"]) not in ids:
            continue
        im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
        lab, fp = _predict_item(model, device, amp_dtype, im, use_tta=use_tta)
        cov = 1.0 - float(np.mean(lab == 0))
        ok += int(not (fp >= 0.5 and cov >= MIN_FOOD_COVERAGE))
        n += 1
        if n >= 300:
            break
    return {"n": n, "reject_pct": round(ok / max(n, 1) * 100, 1)}


def eval_checkpoint(ckpt_path: str, out_json: Optional[str] = None, use_tta: bool = False) -> Dict[str, object]:
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    use_bf16 = device.type == "cuda" and torch.cuda.is_bf16_supported()
    amp_dtype = torch.bfloat16 if use_bf16 else torch.float16

    model = build_b5_model(grad_ckpt=False).to(device)
    model.load_state_dict(torch.load(ckpt_path, map_location="cpu", weights_only=True))
    model.eval()

    thai_cache: list = []
    thai_path = os.path.join(CACHE, "thai_sam_test.parquet")
    foodcal_path = os.path.join(CACHE, "foodcal_test.parquet")
    res: Dict[str, object] = {
        "model": os.path.basename(ckpt_path),
        "backbone": MODEL_ID,
        "input": INPUT,
        "use_tta": use_tta,
        "thai_test": _eval_masked_parquet(model, device, amp_dtype, thai_path, use_tta=use_tta, _cached=thai_cache),
        "thai_daily_test": _eval_masked_parquet(model, device, amp_dtype, thai_path, filter_dishes=DAILY_THAI_DISHES, use_tta=use_tta, _cached=thai_cache),
        "foodcal_test": _eval_masked_parquet(model, device, amp_dtype, foodcal_path, use_tta=use_tta),
        "foodseg103_val": _eval_foodseg_full(model, device, amp_dtype, use_tta=use_tta),
        "uecfoodpix_val": _eval_uec(model, device, amp_dtype, use_tta=use_tta),
        "nonfood_tiny_imagenet": _eval_nonfood(model, device, amp_dtype, use_tta=use_tta),
    }
    if out_json:
        os.makedirs(os.path.dirname(out_json), exist_ok=True)
        with open(out_json, "w", encoding="utf-8") as f:
            json.dump(res, f, ensure_ascii=False, indent=2)
        print(f"Wrote eval -> {out_json}", flush=True)
    print(json.dumps(res, ensure_ascii=False, indent=2), flush=True)
    return res


def check() -> None:
    required = [TRAIN_DATA, VAL_THAI, VAL_FS, TINY, TINY_IDS]
    optional = [
        os.path.join(CACHE, "thai_sam_test.parquet"),
        os.path.join(CACHE, "foodcal_test.parquet"),
        os.path.join(CACHE, "uecfoodpix_val.parquet"),
    ]
    missing = [p for p in required if not os.path.exists(p)]
    print(f"MODEL_ID={MODEL_ID} INPUT={INPUT} MASK_SIZE={MASK_SIZE}")
    print(f"CUDA available={torch.cuda.is_available()} bf16={torch.cuda.is_bf16_supported() if torch.cuda.is_available() else False}")
    for p in required:
        print(f"  [REQ] {'OK' if os.path.exists(p) else 'MISSING'} {p}")
    for p in optional:
        print(f"  [OPT] {'OK' if os.path.exists(p) else 'MISSING'} {p}")
    if missing:
        raise SystemExit(f"Missing required files: {missing}")

    pf = pq.ParquetFile(TRAIN_DATA)
    sample = pf.read_row_group(0).slice(0, 1).to_pylist()[0]
    im = Image.open(io.BytesIO(sample["image_bytes"])).convert("RGB")
    m = np.asarray(Image.open(io.BytesIO(sample["mask_bytes"])), dtype=np.uint8)
    pv, m_out, (nh, nw) = preprocess(im, m, True, random.Random(42))
    assert pv.shape == (3, INPUT, INPUT), f"unexpected pv shape {pv.shape}"
    assert m_out is not None and m_out.shape == (MASK_SIZE, MASK_SIZE), f"unexpected mask shape {m_out.shape}"
    print(f"  Train rows={pf.metadata.num_rows}, sample pv={pv.shape}, mask={m_out.shape}, active={nh}x{nw}")
    print("CHECK OK")


def train() -> None:
    epochs = int(os.environ.get("EPOCHS", "10"))
    batch_size = int(os.environ.get("BATCH_SIZE", "8"))
    grad_accum = int(os.environ.get("GRAD_ACCUM", "2"))
    default_nw = "4" if os.name != "nt" else "2"
    num_workers = int(os.environ.get("NUM_WORKERS", default_nw))
    lr_backbone = float(os.environ.get("LR_BACKBONE", "6e-5"))
    lr_heads = float(os.environ.get("LR_HEADS", "6e-4"))
    grad_ckpt = os.environ.get("GRAD_CKPT", "0") == "1"

    os.makedirs(MODELS, exist_ok=True)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    use_bf16 = device.type == "cuda" and torch.cuda.is_bf16_supported()
    amp_dtype = torch.bfloat16 if use_bf16 else torch.float16

    num_rows = pq.read_metadata(TRAIN_DATA).num_rows
    thai_val_rows = pq.read_table(VAL_THAI).to_pylist()
    print(
        f"SegFormer-B5 Teacher ({NUM_CLASSES} classes, input={INPUT}, mask={MASK_SIZE}, bf16={use_bf16}, grad_ckpt={grad_ckpt}) | "
        f"rows={num_rows}, thai_val={len(thai_val_rows)}, bs={batch_size}x{grad_accum}, workers={num_workers}, epochs={epochs}, "
        f"lr=({lr_backbone}, {lr_heads})",
        flush=True,
    )

    ds = FoodDataset(TRAIN_DATA, num_rows, train=True, seed=42)

    def _make_loader(nw: int) -> DataLoader:
        kw = dict(batch_size=batch_size, shuffle=True, drop_last=True, pin_memory=device.type == "cuda")
        if nw > 0:
            return DataLoader(ds, num_workers=nw, persistent_workers=True, **kw)
        return DataLoader(ds, num_workers=0, **kw)

    loader = _make_loader(num_workers)
    model = build_b5_model(grad_ckpt=grad_ckpt).to(device)
    ema_model = copy.deepcopy(model).to(device).eval()
    for p in ema_model.parameters():
        p.requires_grad_(False)

    backbone = list(model.segformer.segformer.parameters())
    heads = list(model.segformer.decode_head.parameters()) + list(model.food_head.parameters())
    opt = torch.optim.AdamW(
        [{"params": backbone, "lr": lr_backbone}, {"params": heads, "lr": lr_heads}],
        weight_decay=0.02,
    )
    total = epochs * math.ceil(len(loader) / grad_accum)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=[lr_backbone, lr_heads], total_steps=total, pct_start=0.08)
    scaler = torch.amp.GradScaler("cuda", enabled=(device.type == "cuda" and not use_bf16))

    # bg, rice, other_starch, animal_protein, egg, plant_protein, vegetable, fruit, sweets, liquid
    weights = torch.tensor([0.55, 1.40, 1.35, 1.00, 1.50, 1.70, 1.00, 1.20, 1.20, 1.25], device=device)
    ce = nn.CrossEntropyLoss(weight=weights, ignore_index=255, label_smoothing=0.03)
    bce = nn.BCEWithLogitsLoss()
    g_lut = torch.tensor(CLASS_TO_LOSS_GROUP, dtype=torch.long, device=device)

    best = -1e9
    history: List[dict] = []

    init_th = _eval_thai_val(model, device, amp_dtype, thai_val_rows)
    init_fs = _eval_foodseg_and_nonfood(model, device, amp_dtype, limit=500)
    init_score = _val_score(init_th, init_fs)
    history.append({"epoch": 0, "init": {"thai_val": init_th, "fs_val": init_fs, "score": round(init_score, 3)}})
    print(
        f"[epoch 0] INIT score={init_score:.2f} (pg={init_th['plate_group_mIoU']} cls={init_th['class_mIoU']} MAE={init_th['ratio_211_MAE_pp']}, fs={init_fs['plate_group_mIoU']}, nf={init_fs['nonfood_reject']})",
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
            pv = pv.to(device, non_blocking=True)
            m = m.to(device, non_blocking=True)
            food = food.to(device, non_blocking=True)
            with torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
                seg, fl = model(pv)
            seg_f = seg.float()
            probs = torch.softmax(seg_f, dim=1)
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

        raw_th = _eval_thai_val(model, device, amp_dtype, thai_val_rows)
        raw_fs = _eval_foodseg_and_nonfood(model, device, amp_dtype, limit=500)
        raw_score = _val_score(raw_th, raw_fs)

        ema_th = _eval_thai_val(ema_model, device, amp_dtype, thai_val_rows)
        ema_fs = _eval_foodseg_and_nonfood(ema_model, device, amp_dtype, limit=500)
        ema_score = _val_score(ema_th, ema_fs)

        history.append({
            "epoch": ep,
            "train_loss": round(run / max(len(loader), 1), 4),
            "raw": {"thai_val": raw_th, "fs_val": raw_fs, "score": round(raw_score, 3)},
            "ema": {"thai_val": ema_th, "fs_val": ema_fs, "score": round(ema_score, 3)},
        })
        print(
            f"[epoch {ep}] RAW score={raw_score:.2f} (pg={raw_th['plate_group_mIoU']} cls={raw_th['class_mIoU']} MAE={raw_th['ratio_211_MAE_pp']}, fs={raw_fs['plate_group_mIoU']}, nf={raw_fs['nonfood_reject']})"
            f" | EMA score={ema_score:.2f} (pg={ema_th['plate_group_mIoU']} cls={ema_th['class_mIoU']} MAE={ema_th['ratio_211_MAE_pp']}, fs={ema_fs['plate_group_mIoU']}, nf={ema_fs['nonfood_reject']})",
            flush=True,
        )

        if float(ema_fs["nonfood_reject"]) >= 99.0:
            win_score, win_kind, win_m = ema_score, "ema", ema_model
        elif float(raw_fs["nonfood_reject"]) >= 99.0:
            win_score, win_kind, win_m = raw_score, "raw", model
        else:
            win_m = None
            print(f"  WARNING: nonfood_reject < 99% on both raw and ema at epoch {ep}; skipped checkpoint save", flush=True)

        if win_m is not None and win_score > best:
            best = win_score
            torch.save(win_m.state_dict(), CKPT)
            print(f"  saved best ({win_kind}, score={best:.3f}) -> {CKPT}", flush=True)

        with open(HIST_PATH, "w", encoding="utf-8") as f:
            json.dump(history, f, ensure_ascii=False, indent=2)
        if device.type == "cuda":
            torch.cuda.empty_cache()

    torch.save(ema_model.state_dict(), LAST_EMA_CKPT)
    print(f"Saved final EMA checkpoint -> {LAST_EMA_CKPT}", flush=True)

    use_tta = os.environ.get("EVAL_TTA", "0") == "1"
    if os.path.exists(CKPT):
        print("\n=== Full GPU Eval: BEST checkpoint ===", flush=True)
        eval_checkpoint(CKPT, os.path.join(MODELS, f"eval_b5_{TAG}_best.json"), use_tta=use_tta)
    print("\n=== Full GPU Eval: LAST_EMA checkpoint ===", flush=True)
    eval_checkpoint(LAST_EMA_CKPT, os.path.join(MODELS, f"eval_b5_{TAG}_last_ema.json"), use_tta=use_tta)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "train"
    if cmd == "check":
        check()
    elif cmd == "train":
        train()
    elif cmd == "eval":
        ckpt = sys.argv[2] if len(sys.argv) > 2 else CKPT
        out = sys.argv[3] if len(sys.argv) > 3 else os.path.join(MODELS, f"eval_{os.path.splitext(os.path.basename(ckpt))[0]}.json")
        eval_checkpoint(ckpt, out, use_tta=os.environ.get("EVAL_TTA", "0") == "1")
    else:
        raise SystemExit(f"Unknown command: {cmd}")
