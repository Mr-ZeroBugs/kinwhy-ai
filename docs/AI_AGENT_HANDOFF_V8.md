# AI Agent Handoff — KinWhy AI (`v8` 10-Class Training & SAM + Jev Auto-Labeling Pipeline)

Last updated: `2026-12-08` (branch: `v3-rebuild`)

This document captures the exact state, tech stack, techniques, pitfalls discovered, and step-by-step workflow so another developer or AI coding agent can immediately resume training `v8` without re-spending Jev API credits.

---

## 1. Current Progress Snapshot

### What Is Completed & Ready
1. **`v8` 10-class codebase prepared** (active shipped web model `v7` remains intact):
   - [`backend/taxonomy.py`](../backend/taxonomy.py): `CLASSES_V8` (10 classes — drops `mixed_dish` / `M`), `V3_KEEP_INDICES_FOR_V8`, `V3_TO_V8`, `FOODSEG103_TO_V8`.
   - [`training/build_v8_dataset.py`](../training/build_v8_dataset.py): builds `datasets_cache/compiled_v8_train.parquet` using **pure real masks only** (pseudo-labels from `v7` on `THFOOD-50` & `Nutrition5k` are **disabled by default**; opt-in only via `--with-pseudo`).
   - [`training/train_segformer_v8.py`](../training/train_segformer_v8.py): SegFormer-B2 10-class trainer, warm-started from `models/segformer_b2_v7.pt`, with EMA + 6-group loss + ESP32-S3-CAM JPEG/blur augmentation.
   - [`training/export_onnx.py`](../training/export_onnx.py): updated to auto-detect 10-class (`CLASSES_V8`) vs 11-class (`CLASSES_V3`) checkpoints when exporting FP32/FP16 ONNX.
   - [`training/evaluate.py`](../training/evaluate.py): fixed `CLASSES_V8` / `V3_TO_V8_LUT` imports for 10-class evaluation.
2. **Automated `SAM 2.1 + TypeSafe Jev` labeling infrastructure built & verified**:
   - [`training/jev_labeler.py`](../training/jev_labeler.py): automated Jev (`jev-latest`) region reviewer/labeler writing atomically to [`training/thai_labels_team.json`](../training/thai_labels_team.json).
   - [`training/label_studio.py`](../training/label_studio.py): local FastAPI review UI (`http://localhost:8765`) with live reload of `thai_labels_team.json` and `.last_jev_batch.json` (`รอบ Jev ล่าสุด` filter).
   - [`training/sam_label.py`](../training/sam_label.py): updated `LIST_FILES` to `list.json`..`list6.json`, added `--train-only` to `build` so frozen `thai_sam_test.parquet` (149 rows) and `foodcal_test.parquet` (66 rows) are **never overwritten** when merging `thai_labels_team.json`.
3. **Clean Jev-labeled dataset (`training/thai_labels_team.json`)**:
   - Total entries: **`1,341`** (`1,121` usable OK, `220` skipped; **zero Jev re-runs needed**).
   - Overlaps checked: `0` overlap with `thai_sam_test` (`149` rows), skips `split != "train"` & frozen `val/test/calib` automatically in future runs.
   - `datasets_cache/thai_sam/list6.json` has `370` SAM-prepared images (`310` processed by Jev, `60` still untouched and ready).

### What Still Needs To Be Run Next (Critical!)
- **The current `models/segformer_b2_v8.pt` / `public/models/segformer_v8*` on disk came from a polluted run BEFORE `thai_labels_team.json` was cleaned** (details in Section 3 below) — do **NOT** deploy them.
- **Immediate next action:** Rebuild `thai_sam_train.parquet` + `compiled_v8_train.parquet` from the **already cleaned `1,121` labels** and retrain `v8` on GPU (costs **0 Jev credits**).

---

## 2. Benchmark Results So Far (Fixed Yardstick)

All evaluations use the frozen test sets (`thai_sam_test.parquet` n=149, `thai_daily_test` n=110, `foodcal_test.parquet` n=66):

| Run | `thai_test` 2:1:1 MAE (lower better) | `thai_test` mIoU | `thai_test` `carb` / `egg` / `liquid` IoU | `thai_daily` 2:1:1 MAE | `foodcal_test` `bg` IoU / MAE |
|---|---:|---:|---|---:|---|
| **`v7` baseline (11c, `eval_segformer_v7_fp32.json`)** | 8.43 pp | 75.07% | 46.54% / 42.86% / 7.89% | 8.98 pp | 96.55% / 4.25 pp |
| **`v8` Round 1 (~500 Jev, 0 pseudo-label)** | **7.36 pp** | **75.20%** | 52.45% / **59.41%** / 20.18% | **7.43 pp** | **96.36%** / **4.19 pp** |
| **`v8` Round 2 (~1,194 Jev BEFORE cleanup)** | **7.13 pp** | 73.78% | **58.39%** / 48.80% / **32.19%** | 7.57 pp | **45.66%** ⚠️ / 10.12 pp ⚠️ |

**Key takeaway proven in Round 1 & Round 2:**
- Dropping `v7` pseudo-labels and feeding real `SAM + Jev` Thai masks dramatically lifts weak Thai classes (`rice` `55.6% -> 68.3%`, `carb` `46.5% -> 58.4%`, `egg` `42.9% -> 59.4%`, `liquid` `7.9% -> 32.2%`) and removes `KaiThoon`, `EggsStewed`, `SonInLawEggs`, `Joke`, and `PadThai` from the Top-8 worst dishes.

---

## 3. Critical Bug Discovered & Already Fixed (Why Round 2 `bg` IoU Dropped)

### Root Cause
1. In Round 1 soup debugging, we observed that `TomKhaGai` white coconut broth (`rid=1`, 29.3% center) was skipped by `--only-uncertain` (`if prop == 0 and v3conf >= 0.90: skip`), leaving only tiny `0.4–1.6%` foam/oil specks labeled `L`.
2. We relaxed `--only-uncertain` to inspect all `prop == 0` regions `>= 2%` area.
3. **Side effect on Round 2 (800 imgs: `535 fc_*` + `310 g6_*`):** Large **outer table/plate background regions (`prop=0`, `40–80%` area, touching 3–4 image edges)** were sent to Jev. In `render_region_image`, the region's yellow contour wraps *around* the center food, tricking Jev into thinking the outer frame *was* the dish — causing **`1,427` outer-background overrides (`b -> E/P/R/S/V`)** (e.g., `fc_00384` 80.4% background -> `E`, `g6_00277` 100% perimeter -> `E`).
4. As a result, `foodcal_test` `background` pixels were misclassified as `rice` (110k px) and `animal_protein` (176k px), dropping `foodcal_test` `bg` IoU from `96.36% -> 45.66%`.

### Fix Already Applied (No Jev Re-Run Needed!)
- Added `is_confident_outer_bg()` in [`training/jev_labeler.py`](../training/jev_labeler.py):
  - Skips `prop == 0` when:
    - `area_frac < 0.02 and mean_conf >= 0.90` (`only_uncertain`), OR
    - `mean_conf >= 0.85` AND (`edges >= 3` OR `border_frac >= 0.15` OR `iid.startswith("fc_")`).
  - Still sends **interior** `prop == 0` regions (`>= 2%`, `border_frac < 0.15`, `edges <= 2`) such as white soup/broth/steamed egg/porridge to Jev!
- Added `bad_sam_soup` quality gate in `jev_labeler.py`: auto-skips `STRICT_SOUP_DISHES` with `max_L_frac < 0.025`, or any dish with `>= 2` tiny `L` specks (`max_L < 0.015` and `total_L < 0.03`).
- Cleaned [`training/thai_labels_team.json`](../training/thai_labels_team.json) in-place using that exact logic:
  - Reverted **`1,427`** bogus outer-background overrides back to `b`
  - Marked **`12`** low-confidence edge regions as `X`
  - Auto-skipped **`73`** broken SAM items after re-checking `bad_sam` / `bad_sam_soup`
  - **Preserved all `1,201` genuine interior soup/food regions and all food-region labels (`1,121` usable images ready).**

---

## 4. Tech Stack & Techniques Summary

- **Segmentation Architecture:** `SegFormer-B2` (`nvidia/segformer-b2-finetuned-ade-512-512` + binary `food_head`), `512x512` aspect-preserving pad, `output_stride=4` (`128x128` output logits).
- **Training Recipe (`train_segformer_v8.py`):**
  - Warm-start from `models/segformer_b2_v7.pt` slicing classifier `11 -> 10` via `V3_KEEP_INDICES_FOR_V8`.
  - `AdamW` (`backbone lr=3e-5`, `heads lr=2e-4`, `wd=0.02`), `OneCycleLR`, `bs=4 x grad_accum=3`, `epochs=5`, `EMA decay=0.996`.
  - Loss: weighted CE (`label_smoothing=0.03`) + class Dice + `0.4 * (6-group NLL + 6-group Dice)` + `0.4 * food_head BCE`.
  - Augmentations: H/V flip, `±20°` affine rotation, brightness/contrast/color/channel-gain jitter, **20% ESP32-S3-CAM VGA JPEG compression (`quality 12..40`) + Gaussian blur (`0.4..0.9`)**.
  - Best checkpoint gate: requires `nonfood_reject >= 99.0%` and maximizes `0.50 * core4_mIoU - 1.5 * ratio_211_MAE_pp + 0.35 * foodseg_mIoU` on frozen `thai_sam_val.parquet` (`81` rows).
- **SAM 2.1 + Jev Labeling Pipeline:**
  - Step 1 (`sam_label.py prepare`): SAM 2.1 auto masks + `PROPOSER=v7` + `fill_rest()` -> `.npz` + `.jpg`.
  - Step 2 (`jev_labeler.py`):
    - Gate 1 (`usable`): clean original photo (`min_side >= 288`), `noul >= 0.35`.
    - Gate 2 (per-region, concurrent `--workers 8 --image-workers 3`): side-by-side `[original | 30% dimmed + yellow contour]`, `clean_cut noul >= 0.40` + `class_code choice` (`R/S/P/E/T/V/F/W/L/b/X`).
    - Gate 3 (post-region): `bad_sam` (`valid_food < 2%` or `X > 25% & X > food`) + `bad_sam_soup` + `is_confident_outer_bg` guard.
- **Suggested Production Architecture (discussed, not yet implemented in backend):**
  - Train `SegFormer` offline with 5k–10k `SAM + Jev` images so on-device iOS/Web/ESP32 works 100% offline/fast.
  - Optionally at online runtime, call Jev **1x in parallel** (`backend/decision.py`) as a **context gate** (e.g. detecting presence of soup `L`, rice `R`, egg `E`, sweets `W`, fruit `F`) to mask impossible classes before `argmax` and adjust 2:1:1 nutrition advice.

---

## 5. Exact Workflow for Next AI Agent

### Phase A: Retrain `v8` Immediately on Cleaned `1,121` Labels (0 Jev Credits)
Run from repo root (`HF_HUB_OFFLINE=1` already defaulted inside scripts; GPU: RTX 4060 ~4.25 GB VRAM, ~15–17 min/epoch):

```powershell
# 1. Rebuild thai_sam_train.parquet ONLY (do NOT touch frozen test/val sets)
python -u training/sam_label.py build --train-only

# 2. Build 10-class compiled_v8_train.parquet (0 pseudo-labels by default)
python -u training/build_v8_dataset.py

# 3. Train SegFormer-B2 v8 (warm-starts from models/segformer_b2_v7.pt)
python -u training/train_segformer_v8.py train

# 4. Export ONNX (auto-detects 10 classes) & evaluate vs eval_segformer_v7_fp32.json
python -u training/export_onnx.py export models/segformer_b2_v8.pt v8 fp16
$env:THAI_ONLY="1"; python -u training/evaluate.py models/segformer_v8_fp32.onnx public/models/segformer_v8.json
```
Verify:
- `foodcal_test` `background` IoU recovers back near **`~96%`** and `ratio_211_MAE_pp` stays around **`~4%`**
- `thai_test` `ratio_211_MAE_pp` beats `v7` (`8.43`) and Round 1 (`7.36`), while preserving gains in `carb`, `rice`, `egg`, `liquid`, `fruit`.
- Then run full `evaluate.py` (without `THAI_ONLY=1`) to confirm `foodseg103_val`, `uecfoodpix_val`, `nonfood_tiny_imagenet` (`100%`).

### Phase B: Scaling `SAM + Jev` Toward 5,000–10,000 Images
1. **Generate next list (`list7.json`, etc.)** from `datasets_cache/thfood50_train_{0..3}.parquet`, strictly excluding all `(shard, row)` pairs already in `list.json`..`list6.json`. Balance across all 50 `R.THFOOD_DISHES` (especially fruits, noodles, soups, eggs, fried dishes).
2. **Prepare SAM masks & v7 proposals** (MUST keep `PROPOSER=v7` because `sam_label.py` expects 11-class `CODE_OF`):
   ```powershell
   $env:PROPOSER="v7"; $env:HF_HUB_OFFLINE="1"; python -u training/sam_label.py prepare datasets_cache/thai_sam/list7.json
   ```
3. **Run Jev with sanity check FIRST:**
   - First run `--limit 10 --diverse --only-uncertain`, then audit `prop==0 -> food` overrides (`border_frac`, `foodcal` sanity, soup `L` capture) BEFORE launching a 500–2,000 batch!
   - Then scale (e.g., `--limit 500` or `--limit 1000`):
     ```powershell
     $env:TYPESAFE_API_KEY="<user_key_never_commit>"
     python -u training/jev_labeler.py --list all --limit 1000 --diverse --only-uncertain --image-workers 3 --workers 8
     ```
4. **Inspect visually in Label Studio** (if desired):
   ```powershell
   python training/label_studio.py  # http://localhost:8765 -> filter "รอบ Jev ล่าสุด"
   ```
5. Repeat Phase A (`build --train-only` -> `build_v8_dataset.py` -> `train_segformer_v8.py` -> `export_onnx.py` -> `evaluate.py`).

### Important Safety Rules
- **NEVER commit `TYPESAFE_API_KEY` or `.env`** to git.
- **NEVER overwrite frozen benchmarks** (`thai_sam_test.parquet`, `foodcal_test.parquet`, `thai_sam_val.parquet`) — always pass `--train-only` to `sam_label.py build`.
- Wait to run full `v8` web deployment (`public/models/model.json` / iOS bundle swap) until `evaluate.py` passes all criteria cleanly.
