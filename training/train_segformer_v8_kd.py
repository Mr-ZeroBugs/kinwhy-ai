"""Knowledge Distillation: SegFormer-B5 Teacher -> SegFormer-B2 v8 Student (10 classes).

Online distillation on RTX 4060 (8 GB VRAM, BF16):
  - Teacher: `models/segformer_b5_v8_teacher_last_ema.pt` (frozen eval, no HF weight download — config only)
  - Student: `SegFormer-B2` warm-started from `models/segformer_b2_v7.pt` (or `INIT_CKPT`)
  - Loss: `0.65 * L_hard + 0.35 * L_kd_seg (T=2.0 on active region) + 0.10 * L_kd_food`
  - Saves:
      models/segformer_b2_v8_kd.pt            (best EMA by _val_score)
      models/segformer_b2_v8_kd_last_ema.pt   (final EMA)
      models/segformer_b2_v8_kd_history.json

Usage:
    python -u training/train_segformer_v8_kd.py smoke
    python -u training/train_segformer_v8_kd.py train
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
from typing import List, Optional

if os.name == "nt" and sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # broken torchvision wheel workaround on Windows

# Allow ~2 KB AutoConfig fetch for SegFormer-B5 if not cached locally; B2 ADE weights come from cache.
os.environ.setdefault("HF_HUB_OFFLINE", "0")

import numpy as np
import pyarrow.parquet as pq
import torch
import torch.nn as nn
import torch.nn.functional as F
from PIL import Image, ImageFile
from torch.utils.data import DataLoader, Dataset
from transformers import AutoConfig, AutoModelForSemanticSegmentation

ImageFile.LOAD_TRUNCATED_IMAGES = True

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import train_segformer_v8 as T8  # noqa: E402

CACHE = T8.CACHE
MODELS = T8.MODELS
CLASSES = T8.CLASSES
NUM_CLASSES = T8.NUM_CLASSES
TRAIN_DATA = os.environ.get("RUN_DATA", os.path.join(CACHE, "compiled_v8_train.parquet"))
VAL_THAI = os.environ.get("VAL_THAI", os.path.join(CACHE, "thai_sam_val.parquet"))

TEACHER_ID = os.environ.get("TEACHER_ID", "nvidia/segformer-b5-finetuned-ade-640-640")
TEACHER_CKPT = os.environ.get("TEACHER_CKPT", os.path.join(MODELS, "segformer_b5_v8_teacher_last_ema.pt"))
INIT_CKPT = os.environ.get("INIT_CKPT", os.path.join(MODELS, "segformer_b2_v7.pt"))

TAG = os.environ.get("RUN_TAG", "v8_kd")
CKPT = os.path.join(MODELS, f"segformer_b2_{TAG}.pt")
LAST_EMA_CKPT = os.path.join(MODELS, f"segformer_b2_{TAG}_last_ema.pt")
HIST_PATH = os.path.join(MODELS, f"segformer_b2_{TAG}_history.json")


class FoodSegB5Teacher(nn.Module):
    """SegFormer-B5 teacher built from config only (weights loaded directly from local checkpoint)."""

    def __init__(self, model_id: str = TEACHER_ID) -> None:
        super().__init__()
        try:
            cfg = AutoConfig.from_pretrained(model_id, num_labels=NUM_CLASSES, local_files_only=True)
        except OSError:
            cfg = AutoConfig.from_pretrained(model_id, num_labels=NUM_CLASSES, local_files_only=False)
        self.segformer = AutoModelForSemanticSegmentation.from_config(cfg)
        hid = int(self.segformer.config.hidden_sizes[-1])
        self.food_head = nn.Sequential(
            nn.Linear(hid * 2, 256),
            nn.LayerNorm(256),
            nn.SiLU(),
            nn.Dropout(0.2),
            nn.Linear(256, 1),
        )

    def forward(self, pixel_values: torch.Tensor):
        out = self.segformer(pixel_values=pixel_values, output_hidden_states=True)
        feat = out.hidden_states[-1]
        pooled = torch.cat([feat.mean(dim=(2, 3)), feat.amax(dim=(2, 3))], dim=1)
        return out.logits, self.food_head(pooled)


def load_teacher(ckpt_path: str, device: torch.device) -> nn.Module:
    if not os.path.exists(ckpt_path):
        raise FileNotFoundError(f"Teacher checkpoint not found: {ckpt_path}")
    teacher = FoodSegB5Teacher(TEACHER_ID)
    sd = torch.load(ckpt_path, map_location="cpu", weights_only=True)
    teacher.load_state_dict(sd, strict=True)
    teacher.to(device).eval()
    for p in teacher.parameters():
        p.requires_grad_(False)
    return teacher


class FoodDatasetKD(Dataset):
    """Dataset returning preprocessed image, label mask, and active (unpadded) 128x128 mask."""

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
        pv, m128, (nh, nw) = T8.preprocess(im, m, self.train, self._get_rng())
        ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
        active = np.zeros((128, 128), dtype=np.float32)
        active[:ch, :cw] = 1.0
        return (
            torch.from_numpy(pv),
            torch.from_numpy(m128),
            torch.from_numpy(active),
            torch.tensor(float(r["is_food"])),
        )


def compute_kd_loss(
    seg_s: torch.Tensor,
    fl_s: torch.Tensor,
    seg_t: torch.Tensor,
    fl_t: torch.Tensor,
    m: torch.Tensor,
    active: torch.Tensor,
    food: torch.Tensor,
    ce: nn.Module,
    bce: nn.Module,
    g_lut: torch.Tensor,
    temp: float = 2.0,
):
    seg_s_f = seg_s.float()
    probs_s = torch.softmax(seg_s_f, dim=1)
    grp_probs = torch.stack([
        probs_s[:, 0],
        probs_s[:, 3] + probs_s[:, 4] + probs_s[:, 5],
        probs_s[:, 1] + probs_s[:, 2],
        probs_s[:, 6],
        probs_s[:, 7],
        probs_s[:, 8] + probs_s[:, 9],
    ], dim=1)
    grp_target = torch.where(m == 255, 255, g_lut[m.clamp(0, NUM_CLASSES - 1)])
    grp_nll = F.nll_loss(torch.log(grp_probs.clamp_min(1e-6)), grp_target, ignore_index=255)
    grp_dice = T8._dice_from_probs(grp_probs, grp_target, 6)
    l_hard = (
        ce(seg_s_f, m)
        + 0.5 * T8._dice_from_probs(probs_s, m, NUM_CLASSES)
        + 0.4 * (grp_nll + grp_dice)
        + 0.4 * bce(fl_s.squeeze(1).float(), food)
    )

    # Pixel-wise KL distillation on all real image pixels (including boundaries marked 255).
    p_t = F.softmax(seg_t.float() / temp, dim=1)
    log_p_s = F.log_softmax(seg_s_f / temp, dim=1)
    kl_map = (p_t * (torch.log(p_t.clamp_min(1e-7)) - log_p_s)).sum(dim=1) * (temp * temp)
    l_kd_seg = (kl_map * active).sum() / active.sum().clamp_min(1.0)

    l_kd_food = F.mse_loss(
        torch.sigmoid(fl_s.squeeze(1).float() / temp),
        torch.sigmoid(fl_t.squeeze(1).float() / temp),
    )

    total = 0.65 * l_hard + 0.35 * l_kd_seg + 0.10 * l_kd_food
    return total, l_hard, l_kd_seg, l_kd_food


def smoke() -> None:
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    use_bf16 = device.type == "cuda" and torch.cuda.is_bf16_supported()
    amp_dtype = torch.bfloat16 if use_bf16 else torch.float16
    if device.type == "cuda":
        torch.cuda.reset_peak_memory_stats()

    teacher = load_teacher(TEACHER_CKPT, device)
    print(f"Loaded Teacher (strict=True): {TEACHER_CKPT} (bf16={use_bf16})", flush=True)

    student = T8.build_v8_model().to(device)
    if INIT_CKPT and os.path.exists(INIT_CKPT):
        T8.warm_start_model(student, INIT_CKPT)
        print(f"Warm-started Student from {INIT_CKPT}", flush=True)
    student.train()

    opt = torch.optim.AdamW(student.parameters(), lr=1e-5, weight_decay=0.02)
    scaler = torch.amp.GradScaler("cuda", enabled=(device.type == "cuda" and not use_bf16))
    weights = torch.tensor([0.55, 1.40, 1.35, 1.00, 1.50, 1.70, 1.00, 1.20, 1.20, 1.25], device=device)
    ce = nn.CrossEntropyLoss(weight=weights, ignore_index=255, label_smoothing=0.03)
    bce = nn.BCEWithLogitsLoss()
    g_lut = torch.tensor(T8.CLASS_TO_LOSS_GROUP, dtype=torch.long, device=device)

    ds = FoodDatasetKD(TRAIN_DATA, 12, train=True, seed=42)
    loader = DataLoader(ds, batch_size=int(os.environ.get("BATCH_SIZE", "4")), shuffle=False, num_workers=0)

    for step, (pv, m, active, food) in enumerate(loader, 1):
        pv = pv.to(device)
        m = m.to(device)
        active = active.to(device)
        food = food.to(device)
        opt.zero_grad(set_to_none=True)
        with torch.no_grad(), torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
            seg_t, fl_t = teacher(pv)
        with torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
            seg_s, fl_s = student(pv)
        loss, l_hard, l_kd_seg, l_kd_food = compute_kd_loss(
            seg_s, fl_s, seg_t, fl_t, m, active, food, ce, bce, g_lut
        )
        assert torch.isfinite(loss), f"Non-finite loss at step {step}"
        scaler.scale(loss).backward()
        scaler.step(opt)
        scaler.update()
        vram = torch.cuda.max_memory_allocated() / 1e9 if device.type == "cuda" else 0.0
        print(
            f"  smoke step {step}/3: total={loss.item():.4f} hard={l_hard.item():.4f} "
            f"kd_seg={l_kd_seg.item():.4f} kd_food={l_kd_food.item():.4f} peak_vram={vram:.2f}GB",
            flush=True,
        )
        if step >= 3:
            break
    print("SMOKE OK", flush=True)


def train() -> None:
    epochs = int(os.environ.get("EPOCHS", "6"))
    batch_size = int(os.environ.get("BATCH_SIZE", "4"))
    grad_accum = int(os.environ.get("GRAD_ACCUM", "3"))
    num_workers = int(os.environ.get("NUM_WORKERS", "2"))

    os.makedirs(MODELS, exist_ok=True)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    use_bf16 = device.type == "cuda" and torch.cuda.is_bf16_supported()
    amp_dtype = torch.bfloat16 if use_bf16 else torch.float16

    num_rows = pq.read_metadata(TRAIN_DATA).num_rows
    thai_val_rows = pq.read_table(VAL_THAI).to_pylist()
    print(
        f"v8 KD (B5 -> B2, bf16={use_bf16}) | rows={num_rows}, thai_val={len(thai_val_rows)}, "
        f"bs={batch_size}x{grad_accum}, workers={num_workers}, epochs={epochs}",
        flush=True,
    )

    teacher = load_teacher(TEACHER_CKPT, device)
    print(f"Loaded frozen B5 Teacher <- {TEACHER_CKPT}", flush=True)

    ds = FoodDatasetKD(TRAIN_DATA, num_rows, train=True, seed=42)

    def _make_loader(nw: int) -> DataLoader:
        kw = dict(batch_size=batch_size, shuffle=True, drop_last=True, pin_memory=device.type == "cuda")
        if nw > 0:
            return DataLoader(ds, num_workers=nw, persistent_workers=True, **kw)
        return DataLoader(ds, num_workers=0, **kw)

    loader = _make_loader(num_workers)

    student = T8.build_v8_model().to(device)
    if INIT_CKPT and os.path.exists(INIT_CKPT):
        T8.warm_start_model(student, INIT_CKPT)
        print(f"Warm-started B2 Student <- {INIT_CKPT}", flush=True)
    ema_model = copy.deepcopy(student).to(device).eval()
    for p in ema_model.parameters():
        p.requires_grad_(False)

    backbone = list(student.segformer.segformer.parameters())
    heads = list(student.segformer.decode_head.parameters()) + list(student.food_head.parameters())
    opt = torch.optim.AdamW([{"params": backbone, "lr": 2.5e-5}, {"params": heads, "lr": 1.6e-4}], weight_decay=0.02)
    total_steps = epochs * math.ceil(len(loader) / grad_accum)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=[2.5e-5, 1.6e-4], total_steps=total_steps, pct_start=0.08)
    scaler = torch.amp.GradScaler("cuda", enabled=(device.type == "cuda" and not use_bf16))

    # bg, rice, other_starch, animal_protein, egg, plant_protein, vegetable, fruit, sweets, liquid
    weights = torch.tensor([0.55, 1.40, 1.35, 1.00, 1.50, 1.70, 1.00, 1.20, 1.20, 1.25], device=device)
    ce = nn.CrossEntropyLoss(weight=weights, ignore_index=255, label_smoothing=0.03)
    bce = nn.BCEWithLogitsLoss()
    g_lut = torch.tensor(T8.CLASS_TO_LOSS_GROUP, dtype=torch.long, device=device)

    best = -1e9
    history: List[dict] = []

    init_th = T8._eval_thai_val(student, device, thai_val_rows)
    init_fs = T8._eval_foodseg_and_nonfood(student, device, limit=500)
    init_score = T8._val_score(init_th, init_fs)
    history.append({"epoch": 0, "init": {"thai_val": init_th, "fs_val": init_fs, "score": round(init_score, 3)}})
    print(
        f"[epoch 0] INIT score={init_score:.2f} (pg={init_th['plate_group_mIoU']} cls={init_th['class_mIoU']} "
        f"MAE={init_th['ratio_211_MAE_pp']}, fs={init_fs['plate_group_mIoU']}, nf={init_fs['nonfood_reject']})",
        flush=True,
    )
    if device.type == "cuda":
        torch.cuda.empty_cache()

    for ep in range(1, epochs + 1):
        student.train()
        t0 = time.perf_counter()
        run_tot = run_hard = run_kd = 0.0
        opt.zero_grad(set_to_none=True)
        try:
            loader_iter = iter(loader)
        except Exception as exc:
            print(f"DataLoader num_workers={num_workers} failed ({exc}); falling back to num_workers=0", flush=True)
            num_workers = 0
            loader = _make_loader(0)
            loader_iter = iter(loader)

        for step, (pv, m, active, food) in enumerate(loader_iter, 1):
            pv = pv.to(device, non_blocking=True)
            m = m.to(device, non_blocking=True)
            active = active.to(device, non_blocking=True)
            food = food.to(device, non_blocking=True)

            with torch.no_grad(), torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
                seg_t, fl_t = teacher(pv)
            with torch.amp.autocast("cuda", dtype=amp_dtype, enabled=device.type == "cuda"):
                seg_s, fl_s = student(pv)

            loss, l_hard, l_kd_seg, _ = compute_kd_loss(
                seg_s, fl_s, seg_t, fl_t, m, active, food, ce, bce, g_lut
            )
            scaler.scale(loss / grad_accum).backward()
            run_tot += float(loss.item())
            run_hard += float(l_hard.item())
            run_kd += float(l_kd_seg.item())

            if step % grad_accum == 0 or step == len(loader):
                scaler.unscale_(opt)
                torch.nn.utils.clip_grad_norm_(student.parameters(), 1.0)
                scaler.step(opt)
                scaler.update()
                T8._update_ema(ema_model, student, decay=0.996)
                if sched.last_epoch + 1 < total_steps:
                    sched.step()
                opt.zero_grad(set_to_none=True)

            if step % 300 == 0 or step == len(loader):
                vram = f" vram={torch.cuda.max_memory_allocated() / 1e9:.2f}GB" if (ep == 1 and step == 300 and device.type == "cuda") else ""
                print(
                    f"  ep {ep} [{step}/{len(loader)}] total={run_tot / step:.4f} "
                    f"hard={run_hard / step:.4f} kd={run_kd / step:.4f} ({time.perf_counter() - t0:.0f}s){vram}",
                    flush=True,
                )

        raw_th = T8._eval_thai_val(student, device, thai_val_rows)
        raw_fs = T8._eval_foodseg_and_nonfood(student, device, limit=500)
        raw_score = T8._val_score(raw_th, raw_fs)

        ema_th = T8._eval_thai_val(ema_model, device, thai_val_rows)
        ema_fs = T8._eval_foodseg_and_nonfood(ema_model, device, limit=500)
        ema_score = T8._val_score(ema_th, ema_fs)

        history.append({
            "epoch": ep,
            "train_loss": round(run_tot / max(len(loader), 1), 4),
            "train_hard": round(run_hard / max(len(loader), 1), 4),
            "train_kd_seg": round(run_kd / max(len(loader), 1), 4),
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
            win_score, win_kind, win_m = raw_score, "raw", student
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


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "train"
    if cmd == "smoke":
        smoke()
    elif cmd == "train":
        train()
    else:
        raise SystemExit(f"Unknown command: {cmd}")
