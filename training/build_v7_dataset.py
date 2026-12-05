"""Build clean, daily-Thai-focused v7 training and Thai validation parquets.

Outputs:
  datasets_cache/thai_sam_val.parquet     (~81 stratified Thai plates, disjoint from train & test)
  datasets_cache/compiled_v7_train.parquet

Key improvements over relabel_thai.py (v3b) and v6/v6b:
  1. Strict zero leakage: excludes all 149 thai_sam_test + thai_sam_val (+ thai_sam_train) (shard, row) pairs
     from THFOOD-50 sampling.
  2. Uses v6b teacher with proper unpadded horizontal-flip TTA and CONF_MIN = 0.72.
  3. Fixes DISH_ALLOWED_CODES bugs (SonInLawEggs allows rice, KaiJeowMooSaap allows animal_protein, Joke drops mixed_dish).
  4. Keeps ONLY the 265 human-reviewed FoodCal rows (PadSeeEw, Somtam, PadThai, RadNa) x2 and drops the
     280 unreviewed FoodCal rows (which had 0% vegetable labels and hurt v6).
  5. Weights THFOOD-50 pseudo-labels toward 37 everyday daily Thai meals and oversamples clean thai_sam x5 (+1 weak).

Usage:
    python -u training/build_v7_dataset.py
"""

from __future__ import annotations

import collections
import io
import json
import os
import random
import sys
from typing import Dict, List, Set, Tuple

if sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # type: ignore[assignment]

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import numpy as np
import pyarrow as pa
import pyarrow.parquet as pq
import torch
from PIL import Image, ImageFile

ImageFile.LOAD_TRUNCATED_IMAGES = True  # a few THFOOD JPEGs are cut short

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import evaluate as E  # noqa: E402
import relabel_thai as R  # noqa: E402
import train_segformer_v3 as T  # noqa: E402

CLASSES = T.CLASSES_V3
CONF_MIN = 0.72
TEACHER_CKPT = os.environ.get("TEACHER_CKPT", os.path.join(T.MODELS, "segformer_b2_v6b.pt"))
VAL_THAI = os.path.join(T.CACHE, "thai_sam_val.parquet")
OUT = os.path.join(T.CACHE, "compiled_v7_train.parquet")

# 23 core everyday Thai staples -> up to 160 images/dish
PRIORITY_DAILY_DISHES = {
    "PhatKaphrao", "Joke", "KaoManGai", "KaoMooDang", "KhaoMooTodGratiem",
    "StewedPorkLeg", "KhaoMokGai", "KaiJeowMooSaap", "PadThai", "KuayTeowReua",
    "KuayJab", "Yentafo", "Suki", "Somtam", "LarbMoo",
    "GaengJued", "GaengKeawWan", "TomYumGoong", "TomKhaGai", "MassamanGai",
    "KuaKling", "BitterMelonSoup", "SonInLawEggs",
}
# Remaining 14 daily dishes -> up to 120 images/dish; all other 13 dishes -> up to 60 images/dish.

DISH_ALLOWED_CODES: Dict[str, str] = dict(R.DISH_ALLOWED_CODES)
DISH_ALLOWED_CODES.update({
    "SonInLawEggs": "EVR",     # often served on/with steamed rice
    "KaiJeowMooSaap": "EPVR",  # minced pork omelette (contains visible pork + often served with rice)
    "Joke": "RLEPV",           # porridge is rice + broth + toppings, avoid collapsing into mixed_dish
})

WEAK_THAI_CLASSES = {CLASSES.index(n) for n in ("rice", "other_starch", "egg", "plant_protein", "liquid")}
RARE_FS_CLASSES = {CLASSES.index(n) for n in ("egg", "plant_protein", "fruit", "sweets", "liquid")}


def allowed_mask(dish: str) -> np.ndarray:
    names: Set[str] = {"background"} | {R._CODE[c] for c in DISH_ALLOWED_CODES[dish]}
    return np.array([n in names for n in CLASSES], dtype=bool)


@torch.no_grad()
def teacher_probs(model, device, im: Image.Image) -> np.ndarray:
    pv0, _, (nh, nw) = T.preprocess(im, None, False, random.Random(0))
    pv1, _, _ = T.preprocess(im.transpose(Image.FLIP_LEFT_RIGHT), None, False, random.Random(0))
    x = torch.from_numpy(np.stack([pv0, pv1])).to(device)
    with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
        seg, _ = model(x)
    ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
    logits = (seg[0, :, :ch, :cw].float() + torch.flip(seg[1, :, :ch, :cw].float(), dims=[2])) * 0.5
    return torch.softmax(logits, 0).cpu().numpy()


def label_from_probs(p: np.ndarray, allow: np.ndarray | None) -> np.ndarray:
    if allow is not None:
        p = p * allow[:, None, None]
        p = p / np.maximum(p.sum(0, keepdims=True), 1e-6)
    lab = p.argmax(0).astype(np.uint8)
    lab[p.max(0) < CONF_MIN] = 255
    return lab


def load_sam_sr_maps() -> Tuple[Set[Tuple[int, int]], Dict[str, Tuple[int, int]]]:
    work = os.path.join(T.CACHE, "thai_sam")
    test_sr: Set[Tuple[int, int]] = set()
    id_to_sr: Dict[str, Tuple[int, int]] = {}
    for fn in ("list.json", "list2.json", "list4.json"):
        p = os.path.join(work, fn)
        if not os.path.exists(p):
            continue
        for it in json.load(open(p, encoding="utf-8")):
            if "shard" in it and "row" in it:
                sr = (int(it["shard"]), int(it["row"]))
                id_to_sr[it["id"]] = sr
                if it.get("split") == "test":
                    test_sr.add(sr)
    return test_sr, id_to_sr


def split_thai_sam(rng: random.Random) -> Tuple[List[dict], List[dict], List[dict]]:
    ts_rows = pq.read_table(os.path.join(T.CACHE, "thai_sam_train.parquet")).to_pylist()
    thai_sam_all = [r for r in ts_rows if r["source"] == "thai_sam"]
    fc_all = [r for r in ts_rows if r["source"] == "foodcal"]

    by_dish: Dict[str, List[dict]] = {}
    for r in thai_sam_all:
        by_dish.setdefault(r["dish"], []).append(r)

    val_rows: List[dict] = []
    train_rows: List[dict] = []
    for dish, lst in sorted(by_dish.items()):
        lst = list(lst)
        rng.shuffle(lst)
        n = len(lst)
        if n >= 50:
            k = 6
        elif n >= 35:
            k = 4
        elif n >= 24:
            k = 3
        elif n >= 13:
            k = 2
        elif n >= 10:
            k = 1
        elif n == 4 and dish in E.DAILY_THAI_DISHES:
            k = 1
        else:
            k = 0
        val_rows.extend(lst[:k])
        train_rows.extend(lst[k:])
    return train_rows, val_rows, fc_all


def main() -> None:
    rng = random.Random(42)
    test_sr, id_to_sr = load_sam_sr_maps()
    thai_train, thai_val, fc_all = split_thai_sam(rng)

    pq.write_table(pa.Table.from_pylist(thai_val), VAL_THAI)
    print(f"Wrote Thai val split: {len(thai_val)} rows across {len({r['dish'] for r in thai_val})} dishes -> {VAL_THAI}", flush=True)

    excluded_sr: Set[Tuple[int, int]] = set(test_sr)
    for r in thai_val + thai_train:
        sr = id_to_sr.get(r["id"])
        if sr is not None:
            excluded_sr.add(sr)
    print(f"Excluded (shard, row) from THFOOD-50 sampling: {len(excluded_sr)} (test={len(test_sr)})", flush=True)

    rows: List[Dict[str, object]] = []

    # 1. Clean thai_sam train (x5, plus +1x if contains weak Thai classes)
    n_ts_base = n_ts_extra = 0
    for r in thai_train:
        row = {"image_bytes": r["image_bytes"], "mask_bytes": r["mask_bytes"], "is_food": 1.0, "source": "thai_sam"}
        for _ in range(5):
            rows.append(row)
            n_ts_base += 1
        m = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        if WEAK_THAI_CLASSES & set(np.unique(m).tolist()):
            rows.append(row)
            n_ts_extra += 1
    print(f"thai_sam train: {len(thai_train)} unique -> {n_ts_base} base + {n_ts_extra} weak-class repeats = {n_ts_base + n_ts_extra}", flush=True)

    # 2. Reviewed FoodCal everyday Thai rows ONLY (x2)
    gemini_ids = set(json.load(open(os.path.join(T.ROOT, "training", "thai_labels_gemini.json"), encoding="utf-8")).keys())
    fc_kept = [r for r in fc_all if r["id"] in gemini_ids]
    n_fc = 0
    for r in fc_kept:
        row = {"image_bytes": r["image_bytes"], "mask_bytes": r["mask_bytes"], "is_food": 1.0, "source": "foodcal"}
        for _ in range(2):
            rows.append(row)
            n_fc += 1
    print(f"foodcal train: kept {len(fc_kept)} reviewed / dropped {len(fc_all) - len(fc_kept)} unreviewed -> {n_fc} rows", flush=True)

    # 3. FoodSeg103 human masks + rare-class repeat, plus non-food from compiled_v3_train
    n_fs = n_fs_rep = n_nf = 0
    n5k_inputs: List[dict] = []
    for batch in pq.ParquetFile(T.COMPILED_V3).iter_batches(batch_size=256):
        for r in batch.to_pylist():
            src = r["source"]
            if src == "foodseg103":
                rows.append(r)
                n_fs += 1
                m = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
                if RARE_FS_CLASSES & set(np.unique(m).tolist()):
                    rows.append(r)
                    n_fs_rep += 1
            elif src == "nonfood":
                rows.append(r)
                n_nf += 1
            elif src == "nutrition5k":
                n5k_inputs.append(r)
    print(f"FoodSeg103: {n_fs} (+{n_fs_rep} rare repeats), nonfood: {n_nf}", flush=True)

    # 4. Load v6b teacher on CUDA for THFOOD-50 + Nutrition5k pseudo-labels
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    model = T.build_model()
    model.load_state_dict(torch.load(TEACHER_CKPT, map_location="cpu", weights_only=True))
    model.to(device).eval()
    print(f"Loaded teacher {TEACHER_CKPT} on {device}", flush=True)

    locs: Dict[int, List[Tuple[int, int]]] = {}
    for s in range(4):
        lbls = pq.read_table(os.path.join(T.CACHE, f"thfood50_train_{s}.parquet"), columns=["label"])["label"].to_pylist()
        for i, lbl in enumerate(lbls):
            if (s, i) in excluded_sr:
                continue
            locs.setdefault(int(lbl), []).append((s, i))

    want: Dict[int, Dict[int, int]] = {}
    for cls, lst in locs.items():
        dish = R.THFOOD_DISHES[cls]
        cap = 160 if dish in PRIORITY_DAILY_DISHES else (120 if dish in E.DAILY_THAI_DISHES else 60)
        lst = list(lst)
        rng.shuffle(lst)
        for s, i in lst[:cap]:
            want.setdefault(s, {})[i] = cls

    n_th = n_th_skip = 0
    th_ignored: List[float] = []
    for s in range(4):
        idx = 0
        for batch in pq.ParquetFile(os.path.join(T.CACHE, f"thfood50_train_{s}.parquet")).iter_batches(batch_size=64, columns=["image"]):
            for r in batch.to_pylist():
                cls = want.get(s, {}).get(idx)
                idx += 1
                if cls is None:
                    continue
                try:
                    im = T._resize_max(Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB"))
                except Exception:
                    n_th_skip += 1
                    continue
                p = teacher_probs(model, device, im)
                lab = label_from_probs(p, allowed_mask(R.THFOOD_DISHES[cls]))
                food_frac = float(np.isin(lab, list(range(1, len(CLASSES)))).mean())
                valid_frac = float((lab != 255).mean())
                if food_frac < 0.05 or valid_frac < 0.50:
                    n_th_skip += 1
                    continue
                th_ignored.append(1.0 - valid_frac)
                full_lab = np.asarray(Image.fromarray(lab).resize(im.size, Image.NEAREST), dtype=np.uint8)
                jb, pb = T._encode(im, full_lab)
                rows.append({"image_bytes": jb, "mask_bytes": pb, "is_food": 1.0, "source": "thfood50"})
                n_th += 1
        print(f"  THFOOD shard {s}: {n_th} kept, {n_th_skip} skipped", flush=True)
    print(f"THFOOD-50 total: {n_th} kept ({n_th_skip} skipped), mean ignored {np.mean(th_ignored) * 100:.1f}%", flush=True)

    # 5. Re-pseudo-label Nutrition5k
    n_n5k = n_n5k_skip = 0
    for r in n5k_inputs:
        im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
        p = teacher_probs(model, device, im)
        lab = label_from_probs(p, None)
        if float((lab != 255).mean()) < 0.40 or float(np.isin(lab, list(range(1, len(CLASSES)))).mean()) < 0.05:
            n_n5k_skip += 1
            continue
        full_lab = np.asarray(Image.fromarray(lab).resize(im.size, Image.NEAREST), dtype=np.uint8)
        _, pb = T._encode(im, full_lab)
        rows.append({"image_bytes": r["image_bytes"], "mask_bytes": pb, "is_food": 1.0, "source": "nutrition5k"})
        n_n5k += 1
    print(f"Nutrition5k: {n_n5k} kept, {n_n5k_skip} skipped", flush=True)

    # Summary stats
    src_counts = collections.Counter(r["source"] for r in rows)
    cls_px = np.zeros(len(CLASSES), dtype=np.int64)
    ign_list: List[float] = []
    for r in rows:
        m = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        ign_list.append(float((m == 255).mean()))
        cls_px += np.bincount(m[m < len(CLASSES)], minlength=len(CLASSES))
    tot_px = max(int(cls_px.sum()), 1)
    print("Dataset source breakdown:", dict(src_counts), flush=True)
    print(f"Overall mean ignored pixels: {np.mean(ign_list) * 100:.2f}%", flush=True)
    print("Class pixel % (valid):", {CLASSES[i]: round(float(cls_px[i]) / tot_px * 100, 2) for i in range(len(CLASSES))}, flush=True)

    pq.write_table(pa.Table.from_pylist(rows), OUT)
    print(f"Wrote {len(rows)} rows -> {OUT}", flush=True)


if __name__ == "__main__":
    main()
