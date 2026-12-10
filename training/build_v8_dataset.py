"""Build clean, 10-class (no mixed_dish) Thai-focused v8 training parquet.

Outputs:
  datasets_cache/compiled_v8_train.parquet
  (also reuses datasets_cache/thai_sam_val.parquet if present, or creates it with seed=42)

Key improvements over build_v7_dataset.py:
  1. Drops `mixed_dish` -> 10 concrete classes (`backend.taxonomy.CLASSES_V8`).
  2. Uses v7 teacher (models/segformer_b2_v7.pt) with unpadded horizontal-flip TTA,
     slices out the mixed_dish channel, renormalizes over the 10 v8 classes, and
     applies CONF_MIN = 0.72 + cleaned dish priors (no 'M' codes).
  3. Remaps existing v3 masks (thai_sam, reviewed foodcal, foodseg103, nonfood) via
     V3_TO_V8_LUT (`mixed_dish` id 8 -> 255 ignore).
  4. Strict zero leakage: excludes all thai_sam_test + thai_sam_val + thai_sam_train
     (shard, row) pairs from THFOOD-50 sampling.

Usage:
    python -u training/build_v8_dataset.py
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

ImageFile.LOAD_TRUNCATED_IMAGES = True

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import evaluate as E  # noqa: E402
import relabel_thai as R  # noqa: E402
import train_segformer_v3 as T  # noqa: E402
from backend.taxonomy import CLASSES_V8, V3_KEEP_INDICES_FOR_V8, V3_TO_V8  # noqa: E402

CLASSES = CLASSES_V8
NUM_CLASSES = len(CLASSES)
CONF_MIN = 0.72
TEACHER_CKPT = os.environ.get("TEACHER_CKPT", os.path.join(T.MODELS, "segformer_b2_v7.pt"))
VAL_THAI = os.path.join(T.CACHE, "thai_sam_val.parquet")
OUT = os.path.join(T.CACHE, "compiled_v8_train.parquet")

PRIORITY_DAILY_DISHES = {
    "PhatKaphrao", "Joke", "KaoManGai", "KaoMooDang", "KhaoMooTodGratiem",
    "StewedPorkLeg", "KhaoMokGai", "KaiJeowMooSaap", "PadThai", "KuayTeowReua",
    "KuayJab", "Yentafo", "Suki", "Somtam", "LarbMoo",
    "GaengJued", "GaengKeawWan", "TomYumGoong", "TomKhaGai", "MassamanGai",
    "KuaKling", "BitterMelonSoup", "SonInLawEggs", "KaiThoon", "EggsStewed",
}

# Dishes where v6b/v7 teacher pseudo-labels hurt accuracy; rely on human-reviewed SAM labels only.
SKIP_PSEUDO_DISHES = {
    "Joke", "KaiThoon", "EggsStewed", "FriedKale",
    "TomKhaGai", "MassamanGai", "SonInLawEggs", "PadThai",
}

DISH_ALLOWED_CODES: Dict[str, str] = {
    k: v.replace("M", "") for k, v in R.DISH_ALLOWED_CODES.items()
}
DISH_ALLOWED_CODES.update({
    "Dumpling": "PSV",
    "FriedMusselPancakes": "PEVS",
    "KhaoMokGai": "RPV",
    "KkaoKlukKaphi": "RPEVF",
    "PadThai": "SPETV",
    "Joke": "RLEPV",
    "KaiThoon": "EVLP",
    "TomKhaGai": "LPVR",
    "SonInLawEggs": "EVR",
    "KaiJeowMooSaap": "EPVR",
})

WEAK_THAI_CLASSES = {CLASSES.index(n) for n in ("rice", "other_starch", "egg", "plant_protein", "liquid")}
RARE_FS_CLASSES = {CLASSES.index(n) for n in ("egg", "plant_protein", "fruit", "sweets", "liquid")}

V3_TO_V8_LUT = np.full(256, 255, dtype=np.uint8)
for _i, _v in enumerate(V3_TO_V8):
    V3_TO_V8_LUT[_i] = _v


def allowed_mask(dish: str) -> np.ndarray:
    names: Set[str] = {"background"} | {R._CODE[c] for c in DISH_ALLOWED_CODES[dish]}
    return np.array([n in names for n in CLASSES], dtype=bool)


def remap_v3_mask_bytes(mask_bytes: bytes) -> Tuple[np.ndarray, bytes]:
    m3 = np.asarray(Image.open(io.BytesIO(mask_bytes)), dtype=np.uint8)
    m8 = V3_TO_V8_LUT[m3]
    pb = io.BytesIO()
    Image.fromarray(m8).save(pb, format="PNG")
    return m8, pb.getvalue()


@torch.no_grad()
def teacher_probs(model, device, im: Image.Image) -> np.ndarray:
    pv0, _, (nh, nw) = T.preprocess(im, None, False, random.Random(0))
    pv1, _, _ = T.preprocess(im.transpose(Image.FLIP_LEFT_RIGHT), None, False, random.Random(0))
    x = torch.from_numpy(np.stack([pv0, pv1])).to(device)
    with torch.amp.autocast("cuda", enabled=device.type == "cuda"):
        seg, _ = model(x)
    ch, cw = max(1, round(nh / 4)), max(1, round(nw / 4))
    logits = (seg[0, :, :ch, :cw].float() + torch.flip(seg[1, :, :ch, :cw].float(), dims=[2])) * 0.5
    p11 = torch.softmax(logits, 0)
    p10 = p11[V3_KEEP_INDICES_FOR_V8]
    p10 = p10 / p10.sum(0, keepdim=True).clamp_min(1e-6)
    return p10.cpu().numpy()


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
    for fn in ("list.json", "list2.json", "list3.json", "list4.json", "list5.json", "list6.json", "list7.json", "list8.json"):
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

    if os.path.exists(VAL_THAI):
        val_rows = pq.read_table(VAL_THAI).to_pylist()
        val_ids = {r["id"] for r in val_rows}
        train_rows = [r for r in thai_sam_all if r["id"] not in val_ids]
        return train_rows, val_rows, fc_all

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
    pq.write_table(pa.Table.from_pylist(val_rows), VAL_THAI)
    print(f"Wrote Thai val split: {len(val_rows)} rows across {len({r['dish'] for r in val_rows})} dishes -> {VAL_THAI}", flush=True)
    return train_rows, val_rows, fc_all


def main() -> None:
    rng = random.Random(42)
    test_sr, id_to_sr = load_sam_sr_maps()
    thai_train, thai_val, fc_all = split_thai_sam(rng)
    print(f"Thai val split: {len(thai_val)} rows across {len({r['dish'] for r in thai_val})} dishes", flush=True)

    excluded_sr: Set[Tuple[int, int]] = set(test_sr)
    for r in thai_val + thai_train:
        sr = id_to_sr.get(r["id"])
        if sr is not None:
            excluded_sr.add(sr)
    print(f"Excluded (shard, row) from THFOOD-50 sampling: {len(excluded_sr)} (test={len(test_sr)})", flush=True)

    rows: List[Dict[str, object]] = []

    # 1. Clean thai_sam train remapped to v8 (x5, +1x weak Thai classes, +2x scarce skipped-pseudo dishes)
    dish_counts = collections.Counter(r["dish"] for r in thai_train)
    n_ts_base = n_ts_extra = n_ts_scarce = 0
    base_rep = 2 if len(thai_train) >= 3500 else (3 if len(thai_train) >= 1800 else 5)
    for r in thai_train:
        m8, pb8 = remap_v3_mask_bytes(r["mask_bytes"])
        row = {"image_bytes": r["image_bytes"], "mask_bytes": pb8, "is_food": 1.0, "source": "thai_sam"}
        for _ in range(base_rep):
            rows.append(row)
            n_ts_base += 1
        if WEAK_THAI_CLASSES & set(np.unique(m8).tolist()):
            rows.append(row)
            n_ts_extra += 1
        if r["dish"] in SKIP_PSEUDO_DISHES and dish_counts[r["dish"]] <= 15:
            for _ in range(2):
                rows.append(row)
                n_ts_scarce += 1
    print(
        f"thai_sam train: {len(thai_train)} unique -> {n_ts_base} base + {n_ts_extra} weak-class + {n_ts_scarce} scarce-skip-dish = {n_ts_base + n_ts_extra + n_ts_scarce}",
        flush=True,
    )

    # 2. Reviewed FoodCal everyday Thai rows ONLY (x2), remapped to v8
    gemini_ids = set(json.load(open(os.path.join(T.ROOT, "training", "thai_labels_gemini.json"), encoding="utf-8")).keys())
    team_path = os.path.join(T.ROOT, "training", "thai_labels_team.json")
    team_ok_ids = (
        {k for k, v in json.load(open(team_path, encoding="utf-8")).items() if not v.get("skip")}
        if os.path.exists(team_path)
        else set()
    )
    reviewed_fc_ids = gemini_ids | team_ok_ids
    fc_kept = [r for r in fc_all if r["id"] in reviewed_fc_ids]
    n_fc = 0
    for r in fc_kept:
        m8, pb8 = remap_v3_mask_bytes(r["mask_bytes"])
        if float((m8 != 255).mean()) < 0.10:
            continue
        row = {"image_bytes": r["image_bytes"], "mask_bytes": pb8, "is_food": 1.0, "source": "foodcal"}
        for _ in range(2):
            rows.append(row)
            n_fc += 1
    print(f"foodcal train: kept {len(fc_kept)} reviewed / dropped {len(fc_all) - len(fc_kept)} unreviewed -> {n_fc} rows", flush=True)

    # 3. FoodSeg103 human masks remapped to v8 + rare-class repeat, plus non-food
    n_fs = n_fs_rep = n_nf = n_fs_skip = 0
    n5k_inputs: List[dict] = []
    for batch in pq.ParquetFile(T.COMPILED_V3).iter_batches(batch_size=256):
        for r in batch.to_pylist():
            src = r["source"]
            if src == "foodseg103":
                m8, pb8 = remap_v3_mask_bytes(r["mask_bytes"])
                if float((m8 != 255).mean()) < 0.10 or not np.any((m8 > 0) & (m8 < NUM_CLASSES)):
                    n_fs_skip += 1
                    continue
                row = {"image_bytes": r["image_bytes"], "mask_bytes": pb8, "is_food": 1.0, "source": "foodseg103"}
                rows.append(row)
                n_fs += 1
                if RARE_FS_CLASSES & set(np.unique(m8).tolist()):
                    rows.append(row)
                    n_fs_rep += 1
            elif src == "nonfood":
                _, pb8 = remap_v3_mask_bytes(r["mask_bytes"])
                rows.append({"image_bytes": r["image_bytes"], "mask_bytes": pb8, "is_food": 0.0, "source": "nonfood"})
                n_nf += 1
            elif src == "nutrition5k":
                n5k_inputs.append(r)
    print(f"FoodSeg103: {n_fs} (+{n_fs_rep} rare repeats, {n_fs_skip} skipped), nonfood: {n_nf}", flush=True)

    # Pure clean ground-truth mode (default): skip v7 teacher pseudo-labels on THFOOD-50 & Nutrition5k.
    if "--with-pseudo" in sys.argv[1:]:
        # 4. Load v7 teacher (11 classes) on CUDA for THFOOD-50 + Nutrition5k 10-class pseudo-labels
        device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
        model = T.build_model()
        model.load_state_dict(torch.load(TEACHER_CKPT, map_location="cpu", weights_only=True))
        model.to(device).eval()
        print(f"Loaded v7 teacher {TEACHER_CKPT} on {device}", flush=True)

        locs: Dict[int, List[Tuple[int, int]]] = {}
        for s in range(4):
            lbls = pq.read_table(os.path.join(T.CACHE, f"thfood50_train_{s}.parquet"), columns=["label"])["label"].to_pylist()
            for i, lbl in enumerate(lbls):
                if (s, i) in excluded_sr:
                    continue
                locs.setdefault(int(lbl), []).append((s, i))

        want: Dict[int, Dict[int, int]] = {}
        skipped_dishes = 0
        for cls, lst in locs.items():
            dish = R.THFOOD_DISHES[cls]
            if dish in SKIP_PSEUDO_DISHES:
                skipped_dishes += 1
                continue
            cap = 160 if dish in PRIORITY_DAILY_DISHES else (120 if dish in E.DAILY_THAI_DISHES else 60)
            lst = list(lst)
            rng.shuffle(lst)
            for s, i in lst[:cap]:
                want.setdefault(s, {})[i] = cls
        print(f"THFOOD-50 pseudo-label sampling: skipped {skipped_dishes} weak dishes ({sorted(SKIP_PSEUDO_DISHES)})", flush=True)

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
                    food_frac = float(np.isin(lab, list(range(1, NUM_CLASSES))).mean())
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

        # 5. Re-pseudo-label Nutrition5k into 10 v8 classes
        n_n5k = n_n5k_skip = 0
        for r in n5k_inputs:
            im = Image.open(io.BytesIO(r["image_bytes"])).convert("RGB")
            p = teacher_probs(model, device, im)
            lab = label_from_probs(p, None)
            if float((lab != 255).mean()) < 0.40 or float(np.isin(lab, list(range(1, NUM_CLASSES))).mean()) < 0.05:
                n_n5k_skip += 1
                continue
            full_lab = np.asarray(Image.fromarray(lab).resize(im.size, Image.NEAREST), dtype=np.uint8)
            _, pb = T._encode(im, full_lab)
            rows.append({"image_bytes": r["image_bytes"], "mask_bytes": pb, "is_food": 1.0, "source": "nutrition5k"})
            n_n5k += 1
        print(f"Nutrition5k: {n_n5k} kept, {n_n5k_skip} skipped", flush=True)
    else:
        print(f"Skipping v7 teacher pseudo-labels (dropped {len(n5k_inputs)} Nutrition5k + THFOOD-50 pseudo rows); pure clean masks only.", flush=True)

    # Summary stats
    src_counts = collections.Counter(r["source"] for r in rows)
    cls_px = np.zeros(NUM_CLASSES, dtype=np.int64)
    ign_list: List[float] = []
    for r in rows:
        m = np.asarray(Image.open(io.BytesIO(r["mask_bytes"])), dtype=np.uint8)
        ign_list.append(float((m == 255).mean()))
        cls_px += np.bincount(m[m < NUM_CLASSES], minlength=NUM_CLASSES)
    tot_px = max(int(cls_px.sum()), 1)
    print("Dataset source breakdown:", dict(src_counts), flush=True)
    print(f"Overall mean ignored pixels: {np.mean(ign_list) * 100:.2f}%", flush=True)
    print("Class pixel % (valid):", {CLASSES[i]: round(float(cls_px[i]) / tot_px * 100, 2) for i in range(NUM_CLASSES)}, flush=True)

    pq.write_table(pa.Table.from_pylist(rows), OUT)
    print(f"Wrote {len(rows)} rows -> {OUT}", flush=True)


if __name__ == "__main__":
    main()
