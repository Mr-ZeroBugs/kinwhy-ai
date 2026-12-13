"""Evaluate a shipped ONNX segmenter (the exact file the app runs) on a fixed yardstick, so model
versions can be compared fairly.

    python training/evaluate.py public/models/segformer_v2_int8.onnx public/models/model_v2.json
    python training/evaluate.py public/models/segformer_v3_int8.onnx public/models/segformer_v3.json

Metrics
  FoodSeg103 val (2,135 human-labelled images, never trained on):
    plate_group_mIoU   IoU over background / protein / carb / veg / fruit, averaged. Pixels whose
                       ground truth is mixed dish / sweets / liquid are ignored here, so models with
                       and without those classes are compared on the same pixels.
    ratio_211_MAE      mean absolute error, in percentage points, of the veg:carb:protein plate
                       shares the app would show (computed with backend.nutrition.plate_area on the
                       predicted vs ground-truth masks). This is the number users actually see.
    class_mIoU         v3 11-class mIoU (only when the model uses the v3 classes).
  UECFoodPix val (1,000 Japanese meal photos): food-vs-background IoU.
  Tiny-ImageNet non-food (held-out idx % 5 == 0, 300 images): rejection rate with the app's rule.
  THFOOD-50 eval images (Thai dishes, no masks): share recognised as food with the app's rule.
"""

from __future__ import annotations

import io
import json
import os
import sys
import time
from typing import Dict, List

import numpy as np
import onnxruntime as ort
import pyarrow.parquet as pq
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

from backend.nutrition import MIN_FOOD_COVERAGE, plate_area  # noqa: E402
from backend.taxonomy import CLASSES_V3, CLASSES_V8, CLASS_TO_GROUP_SPLIT, FOODSEG103_TO_V3, V3_TO_V8  # noqa: E402

CACHE = os.path.join(ROOT, "datasets_cache")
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

COMPLEX_THAI_DISHES = {
    "TomKhaGai", "TomYumGoong", "GaengJued", "GaengKeawWan", "BitterMelonSoup",
    "MassamanGai", "Joke", "YamWoonSen", "Suki", "KuayTeowReua", "KuayJab",
    "Yentafo", "PorkStickyNoodles", "FriedMusselPancakes", "BooPadPongali",
}

FS_LUT = np.zeros(256, dtype=np.uint8)
for _k, _v in FOODSEG103_TO_V3.items():
    FS_LUT[_k] = _v

V3_TO_V8_LUT = np.full(256, IGNORE, dtype=np.uint8)
for _i, _v in enumerate(V3_TO_V8):
    V3_TO_V8_LUT[_i] = _v


def class_to_eval_group(name: str) -> int:
    if name == "background":
        return 0
    if name in ("mixed_dish", "fried_rice", "sweets", "liquid"):
        return IGNORE
    split = CLASS_TO_GROUP_SPLIT[name]
    return _PRIMARY[max(split, key=split.get)]


V3_TO_EVAL = np.array([class_to_eval_group(n) for n in CLASSES_V3] + [IGNORE] * (256 - len(CLASSES_V3)), dtype=np.int64)


class Model:
    def __init__(self, onnx_path: str, meta_path: str, threads: int = 4) -> None:
        self.meta = json.load(open(meta_path, encoding="utf-8"))
        so = ort.SessionOptions()
        so.intra_op_num_threads = threads
        self.sess = ort.InferenceSession(onnx_path, so, providers=["CPUExecutionProvider"])
        self.classes: List[str] = self.meta["classes"]
        self.to_eval = np.array([class_to_eval_group(n) if n != "fried_rice" else IGNORE for n in self.classes], dtype=np.int64)
        self.mean = np.array(self.meta["mean"], dtype=np.float32)
        self.std = np.array(self.meta["std"], dtype=np.float32)
        self.use_tta = os.environ.get("USE_TTA", "0") == "1"
        self.ms: List[float] = []

    def _run_raw(self, im: Image.Image) -> tuple[np.ndarray, float, float]:
        S = self.meta["input"]
        w, h = im.size
        s = S / max(w, h)
        nw, nh = max(16, round(w * s)), max(16, round(h * s))
        arr = np.asarray(im.resize((nw, nh), Image.BILINEAR), dtype=np.float32) / 255.0
        pv = ((arr - self.mean) / self.std).transpose(2, 0, 1)
        pv = np.pad(pv, ((0, 0), (0, S - nh), (0, S - nw)), mode="edge")[None].astype(np.float32)
        t0 = time.perf_counter()
        out = self.sess.run(None, {"pixel_values": pv})
        dt = (time.perf_counter() - t0) * 1000
        st = self.meta["output_stride"]
        ch, cw = max(1, round(nh / st)), max(1, round(nw / st))
        return out[0][0, :, :ch, :cw], float(out[1].ravel()[0]), dt

    def predict(self, im: Image.Image):
        logits, food_raw, dt = self._run_raw(im)
        if self.use_tta:
            # Flip the unpadded PIL image before resizing/edge-padding so padding stays bottom/right.
            logits_f, food_f, dt_f = self._run_raw(im.transpose(Image.FLIP_LEFT_RIGHT))
            logits = (logits + logits_f[:, :, ::-1]) * 0.5
            food_raw = (food_raw + food_f) * 0.5
            dt += dt_f
        self.ms.append(dt)
        lab = logits.argmax(0).astype(np.uint8)
        # Same speck rule as the browser worker: classes under 0.3% of the image -> background.
        n = lab.size
        for c in range(1, len(self.classes)):
            if 0 < np.count_nonzero(lab == c) < 0.003 * n:
                lab[lab == c] = 0
        food_prob = float(1 / (1 + np.exp(-food_raw)))
        return lab, food_prob

    def class_areas(self, lab: np.ndarray) -> Dict[str, float]:
        cnt = np.bincount(lab.ravel(), minlength=len(self.classes)) / lab.size
        return {self.classes[i]: float(v) for i, v in enumerate(cnt) if v > 0}

    def is_food(self, lab: np.ndarray, food_prob: float) -> bool:
        cov = 1.0 - float(np.mean(lab == 0))
        return food_prob >= 0.5 and cov >= MIN_FOOD_COVERAGE


def _iou(cm: np.ndarray) -> np.ndarray:
    d = np.diag(cm).astype(float)
    u = cm.sum(0) + cm.sum(1) - d
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.where(u > 0, d / u, np.nan)


def _pass_rates(maes: List[float]) -> Dict[str, float]:
    if not maes:
        return {}
    n = len(maes)
    return {
        "within_5pp_pct": round(sum(1 for e in maes if e <= 5.0) / n * 100, 1),
        "within_10pp_pct": round(sum(1 for e in maes if e <= 10.0) / n * 100, 1),
        "bad_over_20pp_pct": round(sum(1 for e in maes if e > 20.0) / n * 100, 1),
    }


def eval_foodseg(m: Model, limit: int | None) -> Dict[str, object]:
    cm = np.zeros((5, 6), dtype=np.int64)
    is_v8 = m.classes == CLASSES_V8
    use_cls = (m.classes == CLASSES_V3) or is_v8
    cls_names = m.classes if use_cls else CLASSES_V3
    ncls = len(cls_names)
    cm_cls = np.zeros((ncls, ncls), dtype=np.int64)
    maes: List[float] = []
    n = 0
    for batch in pq.ParquetFile(os.path.join(CACHE, "foodseg103_val.parquet")).iter_batches(batch_size=32, columns=["image", "label"]):
        for r in batch.to_pylist():
            if limit and n >= limit:
                break
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            gt_raw = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])), dtype=np.uint8)
            if gt_raw.ndim == 3:
                gt_raw = gt_raw[..., 0]
            lab, _ = m.predict(im)
            # Compare at the model's output resolution (what the app uses for areas).
            gt_v3 = np.asarray(Image.fromarray(FS_LUT[gt_raw]).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
            g = V3_TO_EVAL[gt_v3].ravel()
            p = m.to_eval[lab].ravel()
            keep = g != IGNORE
            # Column 5 = "predicted mixed/sweets/liquid" on a pure-group pixel: a miss for the true
            # group (adds to its union) without inflating any other group's union.
            p = np.where(p == IGNORE, 5, p)
            cm += np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)
            if use_cls:
                gt_cls = V3_TO_V8_LUT[gt_v3] if is_v8 else gt_v3
                valid_cls = gt_cls != IGNORE
                gg, pp = gt_cls.ravel()[valid_cls.ravel()].astype(np.int64), lab.ravel()[valid_cls.ravel()].astype(np.int64)
                cm_cls += np.bincount(gg * ncls + pp, minlength=ncls * ncls).reshape(ncls, ncls)

            gt_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(gt_v3.ravel(), minlength=len(CLASSES_V3)) / gt_v3.size) if v > 0}
            a_gt = plate_area(gt_area)["plate_211"]
            a_pr = plate_area(m.class_areas(lab))["plate_211"]
            if a_gt["score"] is not None:
                if a_pr["score"] is None:
                    maes.append(100.0 / 3 * 2)  # predicted nothing on a real plate: count as large error
                else:
                    maes.append(float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")])))
            n += 1
        if limit and n >= limit:
            break
    d = np.diag(cm[:, :5]).astype(float)
    union = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(union > 0, d / np.maximum(union, 1), np.nan)
    out: Dict[str, object] = {
        "n": n,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "plate_group_IoU": {EVAL_GROUPS[i]: round(float(iou[i]) * 100, 2) for i in range(5)},
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2),
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2),
        "pass_rates_211": _pass_rates(maes),
    }
    if use_cls:
        ci = _iou(cm_cls)
        out["class_mIoU"] = round(float(np.nanmean(ci)) * 100, 2)
        out["class_IoU"] = {cls_names[i]: (None if np.isnan(ci[i]) else round(float(ci[i]) * 100, 2)) for i in range(ncls)}
    return out


def eval_masked_parquet(
    m: Model,
    path: str,
    filter_dishes: set[str] | None = None,
    exclude_dishes: set[str] | None = None,
    _cached: list | None = None,
) -> Dict[str, object]:
    """Evaluate a parquet test set containing image_bytes, mask_bytes, and dish columns.
    Pixels marked uncertain (255) are ignored."""
    if not os.path.exists(path):
        return {}
    is_v8 = m.classes == CLASSES_V8
    use_cls = (m.classes == CLASSES_V3) or is_v8
    cls_names = m.classes if use_cls else CLASSES_V3
    ncls = len(cls_names)
    cm = np.zeros((5, 6), dtype=np.int64)
    cm_cls = np.zeros((ncls, ncls), dtype=np.int64)
    dish_cm_grp: Dict[str, np.ndarray] = {}
    dish_cm_cls: Dict[str, np.ndarray] = {}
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
            lab, _ = m.predict(im)
            entries.append((r["dish"], gt_full, lab))
        if _cached is not None:
            _cached.extend(entries)

    for dish, gt_full, lab in entries:
        if filter_dishes is not None and dish not in filter_dishes:
            continue
        if exclude_dishes is not None and dish in exclude_dishes:
            continue
        n_rows += 1
        gt = np.asarray(Image.fromarray(gt_full).resize(lab.shape[::-1], Image.NEAREST), dtype=np.uint8)
        valid = gt != IGNORE
        g = np.where(valid, V3_TO_EVAL[np.minimum(gt, 255)], IGNORE).ravel()
        p = m.to_eval[lab].ravel()
        keep = g != IGNORE
        p = np.where(p == IGNORE, 5, p)
        grp_bc = np.bincount(g[keep] * 6 + p[keep], minlength=30).reshape(5, 6)
        cm += grp_bc
        if dish not in dish_cm_grp:
            dish_cm_grp[dish] = np.zeros((5, 6), dtype=np.int64)
        dish_cm_grp[dish] += grp_bc
        if use_cls:
            gt_cls = V3_TO_V8_LUT[np.minimum(gt, 255)] if is_v8 else gt
            valid_cls = gt_cls != IGNORE
            gg, pp = gt_cls.ravel()[valid_cls.ravel()].astype(np.int64), lab.ravel()[valid_cls.ravel()].astype(np.int64)
            cls_bc = np.bincount(gg * ncls + pp, minlength=ncls * ncls).reshape(ncls, ncls)
            cm_cls += cls_bc
            if dish not in dish_cm_cls:
                dish_cm_cls[dish] = np.zeros((ncls, ncls), dtype=np.int64)
            dish_cm_cls[dish] += cls_bc
        # 2:1:1 on the reviewed pixels only (uncertain pixels removed from both sides).
        gt_area = {CLASSES_V3[i]: float(v) for i, v in enumerate(np.bincount(gt[valid], minlength=len(CLASSES_V3)) / max(valid.sum(), 1)) if v > 0}
        pl = lab[valid]
        pr_area = {m.classes[i]: float(v) for i, v in enumerate(np.bincount(pl, minlength=len(m.classes)) / max(pl.size, 1)) if v > 0}
        a_gt, a_pr = plate_area(gt_area)["plate_211"], plate_area(pr_area)["plate_211"]
        if a_gt["score"] is not None:
            e = 100.0 / 3 * 2 if a_pr["score"] is None else float(np.mean([abs(a_gt["ratio"][k] - a_pr["ratio"][k]) for k in ("veg", "carb", "protein")]))
            maes.append(e)
            per_dish.setdefault(dish, []).append(e)
    d = np.diag(cm[:, :5]).astype(float)
    union = cm.sum(1) + cm[:, :5].sum(0) - d
    iou = np.where(union > 0, d / np.maximum(union, 1), np.nan)

    dish_grp_vals: Dict[int, List[float]] = {i: [] for i in range(5)}
    for dcm in dish_cm_grp.values():
        dd = np.diag(dcm[:, :5]).astype(float)
        uu = dcm.sum(1) + dcm[:, :5].sum(0) - dd
        for i in range(5):
            if uu[i] >= 100:
                dish_grp_vals[i].append(float(dd[i] / uu[i]) * 100.0)
    macro_grp = {EVAL_GROUPS[i]: (round(float(np.mean(dish_grp_vals[i])), 2) if dish_grp_vals[i] else None) for i in range(5)}
    macro_grp_vals = [v for v in macro_grp.values() if v is not None]

    dish_mae_means = [(k, round(float(np.mean(v)), 1)) for k, v in per_dish.items()]
    out: Dict[str, object] = {
        "n": n_rows,
        "plate_group_mIoU": round(float(np.nanmean(iou)) * 100, 2),
        "plate_group_IoU": {EVAL_GROUPS[i]: round(float(iou[i]) * 100, 2) for i in range(5)},
        "macro_dish_plate_group_mIoU": round(float(np.mean(macro_grp_vals)), 2) if macro_grp_vals else None,
        "macro_dish_plate_group_IoU": macro_grp,
        "ratio_211_MAE_pp": round(float(np.mean(maes)), 2) if maes else None,
        "ratio_211_MAE_median_pp": round(float(np.median(maes)), 2) if maes else None,
        "pass_rates_211": _pass_rates(maes),
        "best_dishes_211_MAE": dict(sorted(dish_mae_means, key=lambda x: x[1])[:15]),
        "worst_dishes_211_MAE": dict(sorted(dish_mae_means, key=lambda x: -x[1])[:15]),
    }
    if use_cls:
        ci = _iou(cm_cls)
        out["class_mIoU"] = round(float(np.nanmean(ci)) * 100, 2)
        out["class_IoU"] = {cls_names[i]: (None if np.isnan(ci[i]) else round(float(ci[i]) * 100, 2)) for i in range(ncls)}

        dish_cls_vals: Dict[int, List[float]] = {i: [] for i in range(ncls)}
        dish_cls_rows: Dict[int, List[Dict[str, object]]] = {i: [] for i in range(ncls)}
        for dish_name, dcm in dish_cm_cls.items():
            dd = np.diag(dcm).astype(float)
            gt_s = dcm.sum(1)
            pr_s = dcm.sum(0)
            uu = gt_s + pr_s - dd
            for i in range(ncls):
                if uu[i] >= 100:
                    val = float(dd[i] / uu[i]) * 100.0
                    dish_cls_vals[i].append(val)
                    if uu[i] >= 200:
                        dish_cls_rows[i].append({
                            "dish": dish_name,
                            "iou": round(val, 1),
                            "gt_px": int(gt_s[i]),
                            "pr_px": int(pr_s[i]),
                        })
        macro_cls = {cls_names[i]: (round(float(np.mean(dish_cls_vals[i])), 2) if dish_cls_vals[i] else None) for i in range(ncls)}
        macro_cls_vals = [v for v in macro_cls.values() if v is not None]
        out["macro_dish_class_mIoU"] = round(float(np.mean(macro_cls_vals)), 2) if macro_cls_vals else None
        out["macro_dish_class_IoU"] = macro_cls

        diag: Dict[str, object] = {}
        for i in range(ncls):
            gt_tot = int(cm_cls[i].sum())
            confs = [
                {"pred": cls_names[j], "pct": round(float(cm_cls[i, j]) / max(gt_tot, 1) * 100.0, 1)}
                for j in range(ncls) if j != i and cm_cls[i, j] > 0
            ]
            confs = [c for c in sorted(confs, key=lambda x: -float(x["pct"])) if float(c["pct"]) >= 1.0][:2]
            worst_c = sorted(dish_cls_rows[i], key=lambda x: float(x["iou"]))[:3]
            diag[cls_names[i]] = {
                "micro_iou": None if np.isnan(ci[i]) else round(float(ci[i]) * 100, 2),
                "macro_dish_iou": macro_cls[cls_names[i]],
                "n_dishes": len(dish_cls_vals[i]),
                "top_confusions": confs,
                "worst_dishes": worst_c,
            }
        out["class_diagnostics"] = diag
    return out


def eval_thai(m: Model) -> Dict[str, object]:
    """Thai test set (training/sam_label.py): SAM-drawn regions, every region checked by a reviewer.
    Pixels marked uncertain (255) are ignored. Images never used in any training run."""
    return eval_masked_parquet(m, os.path.join(CACHE, "thai_sam_test.parquet"))


def eval_uec(m: Model, limit: int | None) -> Dict[str, object]:
    inter = union = 0
    n = 0
    for batch in pq.ParquetFile(os.path.join(CACHE, "uecfoodpix_val.parquet")).iter_batches(batch_size=32):
        for r in batch.to_pylist():
            if limit and n >= limit:
                break
            im = Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB")
            gt = np.asarray(Image.open(io.BytesIO(r["label"]["bytes"])).convert("RGB"), dtype=np.uint8)[..., 0] > 0
            lab, _ = m.predict(im)
            gt = np.asarray(Image.fromarray(gt.astype(np.uint8)).resize(lab.shape[::-1], Image.NEAREST), dtype=bool)
            pr = lab > 0
            inter += int(np.count_nonzero(gt & pr))
            union += int(np.count_nonzero(gt | pr))
            n += 1
        if limit and n >= limit:
            break
    return {"n": n, "food_IoU": round(inter / max(union, 1) * 100, 2)}


def eval_nonfood(m: Model) -> Dict[str, object]:
    ids = set(json.load(open(os.path.join(CACHE, "tiny_nonfood_ids.json")))["non_food_ids"])
    rows = pq.ParquetFile(os.path.join(CACHE, "tiny_imagenet_val.parquet")).read_row_group(0).to_pylist()
    ok = n = 0
    for i, r in enumerate(rows):
        if i % 5 != 0 or int(r["label"]) not in ids:
            continue
        lab, fp = m.predict(Image.open(io.BytesIO(r["image"]["bytes"])).convert("RGB"))
        ok += int(not m.is_food(lab, fp))
        n += 1
        if n >= 300:
            break
    return {"n": n, "reject_pct": round(ok / max(n, 1) * 100, 1)}


def eval_thfood(m: Model) -> Dict[str, object]:
    d = os.path.join(CACHE, "thfood50_samples")
    files = sorted(f for f in os.listdir(d) if f.endswith(".jpg"))
    ok = 0
    for f in files:
        lab, fp = m.predict(Image.open(os.path.join(d, f)).convert("RGB"))
        ok += int(m.is_food(lab, fp))
    return {"n": len(files), "recognised_as_food_pct": round(ok / max(len(files), 1) * 100, 1)}


def write_markdown_report(res: Dict[str, object], report_path: str) -> None:
    lines: List[str] = [
        f"# Evaluation Report: `{res.get('model')}` ({res.get('version')}, TTA={res.get('use_tta')})",
        "",
        "## 1. Overall & Stratified Summary (Product Pass Rates)",
        "",
        "| Dataset Slice | N | Plate mIoU (Macro Dish) | 2:1:1 MAE (Mean / Med) | `<= 5 pp` | `<= 10 pp` | `> 20 pp` |",
        "| :--- | :---: | :---: | :---: | :---: | :---: | :---: |",
    ]
    slice_order = [
        ("foodcal_test", "FoodCal Real Plates"),
        ("thai_everyday_clean", "Thai Everyday Clean"),
        ("thai_test", "THFOOD-50 All Test"),
        ("thai_daily_test", "THFOOD-50 Daily Dishes"),
        ("thai_complex_soup_mixed", "Thai Complex (Soup / Mixed / Curry)"),
        ("foodseg103_val", "FoodSeg103 Val"),
    ]
    for key, label in slice_order:
        d = res.get(key)
        if not isinstance(d, dict) or not d:
            continue
        pr = d.get("pass_rates_211") or {}
        macro = d.get("macro_dish_plate_group_mIoU")
        pg_str = f"{d.get('plate_group_mIoU')}%" + (f" ({macro}%)" if macro is not None else "")
        mae_str = f"{d.get('ratio_211_MAE_pp')} / {d.get('ratio_211_MAE_median_pp')} pp"
        lines.append(
            f"| **{label}** (`{key}`) | {d.get('n')} | {pg_str} | {mae_str} | "
            f"{pr.get('within_5pp_pct', '-')}% | {pr.get('within_10pp_pct', '-')}% | {pr.get('bad_over_20pp_pct', '-')}% |"
        )
    uec = res.get("uecfoodpix_val") or {}
    nf = res.get("nonfood_tiny_imagenet") or {}
    thf = res.get("thfood50_samples") or {}
    lines.append("")
    lines.append(
        f"- **UECFoodPix (`n={uec.get('n')}`):** `food_IoU = {uec.get('food_IoU')}%` | "
        f"**Non-food reject (`n={nf.get('n')}`):** `{nf.get('reject_pct')}%` | "
        f"**THFOOD food gate (`n={thf.get('n')}`):** `{thf.get('recognised_as_food_pct')}%` | "
        f"**CPU median:** `{res.get('cpu_ms_median')} ms`"
    )

    th = res.get("thai_test") or {}
    diag = th.get("class_diagnostics") if isinstance(th, dict) else None
    if isinstance(diag, dict) and diag:
        lines.extend([
            "",
            "## 2. Per-Class Honest Diagnostics (`thai_test`: Micro vs Macro Per-Dish IoU)",
            "",
            f"- Overall `class_mIoU`: **Micro `{th.get('class_mIoU')}%`** | **Macro Per-Dish `{th.get('macro_dish_class_mIoU')}%`** *(1 dish = 1 equal vote)*",
            "",
            "| Class | Micro IoU | Macro Dish IoU (Dishes) | Top Confusions (`GT -> Pred`) | Worst Culprit Dishes |",
            "| :--- | :---: | :---: | :--- | :--- |",
        ])
        for cls_name, info in diag.items():
            confs = ", ".join(f"`{c['pred']}` ({c['pct']}%)" for c in info.get("top_confusions", [])) or "—"
            worsts = ", ".join(
                f"{w['dish']} ({w['iou']}%, gt={w['gt_px']}/pr={w['pr_px']})"
                for w in info.get("worst_dishes", [])
            ) or "—"
            mi = f"{info['micro_iou']}%" if info.get("micro_iou") is not None else "—"
            ma = f"{info['macro_dish_iou']}%" if info.get("macro_dish_iou") is not None else "—"
            lines.append(f"| `{cls_name}` | {mi} | {ma} (`{info.get('n_dishes', 0)}`) | {confs} | {worsts} |")

    if isinstance(th, dict) and (th.get("best_dishes_211_MAE") or th.get("worst_dishes_211_MAE")):
        lines.extend(["", "## 3. Per-Dish 2:1:1 MAE Breakdown (`thai_test`)", ""])
        best_d = th.get("best_dishes_211_MAE") or {}
        worst_d = th.get("worst_dishes_211_MAE") or {}
        lines.append("### Top 15 Best Everyday / Clean Dishes")
        lines.append("")
        lines.append("| Dish | 2:1:1 MAE | | Worst Dish | 2:1:1 MAE |")
        lines.append("| :--- | :---: | :---: | :--- | :---: |")
        b_items = list(best_d.items())
        w_items = list(worst_d.items())
        for idx in range(max(len(b_items), len(w_items))):
            bd, bv = b_items[idx] if idx < len(b_items) else ("—", "—")
            wd, wv = w_items[idx] if idx < len(w_items) else ("—", "—")
            bv_s = f"{bv} pp" if bv != "—" else "—"
            wv_s = f"{wv} pp" if wv != "—" else "—"
            lines.append(f"| {bd} | {bv_s} | | {wd} | {wv_s} |")

    with open(report_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def main() -> None:
    onnx_path, meta_path = sys.argv[1], sys.argv[2]
    limit = int(sys.argv[3]) if len(sys.argv) > 3 else None
    m = Model(onnx_path, meta_path)
    res: Dict[str, object] = {"model": os.path.basename(onnx_path), "version": m.meta.get("version"), "use_tta": m.use_tta}
    thai_cache: list = []
    thai_path = os.path.join(CACHE, "thai_sam_test.parquet")
    foodcal_path = os.path.join(CACHE, "foodcal_test.parquet")
    res["thai_test"] = eval_masked_parquet(m, thai_path, _cached=thai_cache)
    res["thai_everyday_clean"] = eval_masked_parquet(m, thai_path, exclude_dishes=COMPLEX_THAI_DISHES, _cached=thai_cache)
    res["thai_complex_soup_mixed"] = eval_masked_parquet(m, thai_path, filter_dishes=COMPLEX_THAI_DISHES, _cached=thai_cache)
    res["thai_daily_test"] = eval_masked_parquet(m, thai_path, filter_dishes=DAILY_THAI_DISHES, _cached=thai_cache)
    res["foodcal_test"] = eval_masked_parquet(m, foodcal_path)
    if os.environ.get("THAI_ONLY"):
        res["cpu_ms_median"] = round(float(np.median(m.ms)), 1)
        print(json.dumps(res, ensure_ascii=False, indent=2))
        return
    print(json.dumps(res["thai_test"], ensure_ascii=False), flush=True)
    res["foodseg103_val"] = eval_foodseg(m, limit)
    print(json.dumps(res["foodseg103_val"], ensure_ascii=False), flush=True)
    res["uecfoodpix_val"] = eval_uec(m, limit)
    res["nonfood_tiny_imagenet"] = eval_nonfood(m)
    res["thfood50_samples"] = eval_thfood(m)
    res["cpu_ms_median"] = round(float(np.median(m.ms)), 1)
    suffix = "_tta" if m.use_tta else ""
    stem = os.path.splitext(os.path.basename(onnx_path))[0]
    out = os.path.join(ROOT, "training", f"eval_{stem}{suffix}.json")
    report_path = os.path.join(ROOT, "training", f"eval_report_{stem}{suffix}.md")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(res, f, ensure_ascii=False, indent=2)
    write_markdown_report(res, report_path)
    print(f"Wrote Markdown report -> {report_path}", flush=True)
    print(json.dumps(res, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
