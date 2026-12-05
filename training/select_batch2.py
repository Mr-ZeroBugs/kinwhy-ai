"""Batch 2 for the second reviewer: training photos of the dishes v4 is weakest on, plus hidden
calibration copies of photos already labelled in batch 1 (to measure how well the reviewer agrees).

Writes datasets_cache/thai_sam/list2.json (ids g2_00001...) and calib_map.json (g2 id -> batch-1 id).
Calibration copies reuse the batch-1 SAM regions exactly (same .npz), so agreement compares labels only.

    python training/select_batch2.py
"""

from __future__ import annotations

import json
import os
import random
import shutil
import sys

import pyarrow.parquet as pq

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from relabel_thai import THFOOD_DISHES  # noqa: E402
from sam_label import CACHE, WORK  # noqa: E402

# Dishes v4 gets most wrong on the Thai test set, and dishes that carry tofu/beans (weakest class).
WANT = {
    "Joke": 25, "HoyLaiPrikPao": 25, "Dumpling": 25, "KuaKling": 20, "PadThai": 20, "MassamanGai": 20,
    "GaengKeawWan": 20, "KaiJeowMooSaap": 15, "GaengJued": 20, "Somtam": 15, "LarbMoo": 15,
}
N_CALIB = 30


def main() -> None:
    rng = random.Random(23)
    used = json.load(open(os.path.join(WORK, "list.json"), encoding="utf-8"))
    used_keys = {(it["shard"], it["row"]) for it in used}
    want_cls = {THFOOD_DISHES.index(d): d for d in WANT}
    pool: dict = {d: [] for d in WANT}
    for s in range(4):
        labels = pq.read_table(os.path.join(CACHE, f"thfood50_train_{s}.parquet"), columns=["label"])["label"].to_pylist()
        for row, lbl in enumerate(labels):
            d = want_cls.get(int(lbl))
            if d and (s, row) not in used_keys:
                pool[d].append((s, row))
    picks = []
    for d, n in WANT.items():
        rng.shuffle(pool[d])
        picks += [{"shard": s, "row": r, "dish": d, "split": "train"} for s, r in pool[d][:n]]
        print(f"{d:16s} picked {min(n, len(pool[d])):3d} of {len(pool[d])} available")

    # Calibration: batch-1 training images already labelled, spread across dishes.
    done = json.load(open(os.path.join(os.path.dirname(WORK), "..", "training", "thai_labels.json"), encoding="utf-8")) \
        if False else json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "thai_labels.json"), encoding="utf-8"))
    # Same dishes as the new photos, so the dish name in a sheet title cannot reveal a calibration copy.
    cand = [it for it in used if it["split"] == "train" and it["dish"] in WANT and it["id"] in done and not done[it["id"]].get("skip")]
    rng.shuffle(cand)
    seen_dish, calib = set(), []
    for it in cand:  # one per dish first, then fill
        if it["dish"] not in seen_dish:
            calib.append(it)
            seen_dish.add(it["dish"])
        if len(calib) == N_CALIB:
            break
    calib += [it for it in cand if it not in calib][: N_CALIB - len(calib)]

    entries = picks + [{"calib_of": it["id"], "dish": it["dish"], "split": "calib", "shard": it["shard"], "row": it["row"]} for it in calib]
    rng.shuffle(entries)  # calibration copies are not distinguishable by position or id
    items, calib_map = [], {}
    for i, e in enumerate(entries, 1):
        iid = f"g2_{i:05d}"
        if "calib_of" in e:
            src = e.pop("calib_of")
            calib_map[iid] = src
            for ext in ("npz", "jpg"):
                shutil.copyfile(os.path.join(WORK, f"{src}.{ext}"), os.path.join(WORK, f"{iid}.{ext}"))
        items.append({"id": iid, **e})
    json.dump(items, open(os.path.join(WORK, "list2.json"), "w", encoding="utf-8"), indent=1)
    json.dump(calib_map, open(os.path.join(WORK, "calib_map.json"), "w", encoding="utf-8"), indent=1)
    print(f"batch 2: {len(picks)} new + {len(calib_map)} calibration = {len(items)} images")


if __name__ == "__main__":
    main()
