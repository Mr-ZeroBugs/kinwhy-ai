# AI Agent Handoff — KinWhy AI (`v8` 10-Class Training & SAM + Jev Pipeline)

Last updated: `2026-12-08` (branch: `v3-rebuild`)

This file is written for the next AI coding agent taking over on another machine so it can resume training, data scaling, and evaluation cleanly without repeating mistakes or wasting TypeSafe Jev API credits.

---

## 1. Current Progress Snapshot (Verified on Disk)

### Completed Work
1. **10-Class `v8` Architecture & Training Pipeline** (`mixed_dish` / `M` removed -> `CLASSES_V8` in [`backend/taxonomy.py`](../backend/taxonomy.py); active web model [`public/models/model.json`](../public/models/model.json) still points to `v7`):
   - [`training/build_v8_dataset.py`](../training/build_v8_dataset.py): builds `datasets_cache/compiled_v8_train.parquet` using **100% real masks only** (`v7` teacher pseudo-labels on `THFOOD-50` & `Nutrition5k` are **OFF by default**; opt-in via `--with-pseudo`). Uses adaptive `base_rep = 3 if len(thai_train) >= 1800 else 5` so large Thai datasets do not over-repeat.
   - [`training/train_segformer_v8.py`](../training/train_segformer_v8.py): SegFormer-B2 10-class trainer (`512x512`, `output_stride=4`), warm-started from `models/segformer_b2_v7.pt` via `V3_KEEP_INDICES_FOR_V8`, EMA (`decay=0.996`), weighted CE + Dice + 6-group loss + food_head BCE, ESP32-S3-CAM VGA JPEG (`quality 12..40`) + blur augmentations.
   - [`training/export_onnx.py`](../training/export_onnx.py): auto-detects 10-class vs 11-class checkpoints and exports FP32 + FP16 ONNX + JSON metadata.
   - [`training/evaluate.py`](../training/evaluate.py): supports both 11-class (`v7`) and 10-class (`v8`) evaluation on the exact same frozen yardstick.
2. **Automated `SAM 2.1 + TypeSafe Jev` Labeling Pipeline**:
   - [`training/sam_label.py`](../training/sam_label.py): `LIST_FILES` covers `list.json`..`list7.json`, `build --train-only` updates ONLY `thai_sam_train.parquet` (never touches frozen test sets).
   - [`training/jev_labeler.py`](../training/jev_labeler.py): automated TypeSafe System One (`jev-latest`) reviewer writing atomically to [`training/thai_labels_team.json`](../training/thai_labels_team.json), with tightened `is_confident_outer_bg()` guard, `bad_sam` + `bad_sam_soup` quality gates, `--list all`, `--diverse`, `--image-workers 3 --workers 8`, and auto-skip of human-labeled / frozen `val/test/calib` IDs.
   - [`training/label_studio.py`](../training/label_studio.py): local FastAPI review UI (`http://localhost:8765`) with live reload of `thai_labels_team.json` and `.last_jev_batch.json`.
3. **Completed Labeling & Overnight `v8` Training Run**:
   - `list7.json`: generated `1,940` unused `THFOOD-50` images across all 50 dishes (`38–39/dish`, `0` overlap with `list..list6`) and prepared all `1,940` SAM 2.1 masks.
   - [`training/thai_labels_team.json`](../training/thai_labels_team.json): **`3,340` total entries (`2,953` clean usable, `387` auto-skipped)**; latest `1,990`-image Jev run completed `1,824` labeled / `165` skipped / `1` error (`58,021` calls in `1,017.2s`) and passed audit with **`OUTER_BG_BAD_COUNT = 0`**.
   - Latest dataset (`datasets_cache/compiled_v8_train.parquet`): **`19,635` clean rows** (`thai_sam` `2,775` unique -> `10,285` rows + `foodcal` `494` reviewed -> `988` + `foodseg103` `7,562` + `nonfood` `800`; `0` pseudo-labels; `background` pixel share `44.09%`).
   - Exported & benchmarked: `models/segformer_b2_v8.pt`, `models/segformer_v8_fp32.onnx`, [`public/models/segformer_v8_fp16.onnx`](../public/models/segformer_v8_fp16.onnx), [`public/models/segformer_v8.json`](../public/models/segformer_v8.json), [`training/eval_segformer_v8_fp32.json`](../training/eval_segformer_v8_fp32.json).

---

## 2. Full Benchmark Comparison (`v7` vs Latest `v8`)

Fixed frozen test sets ([`training/eval_segformer_v7_fp32.json`](../training/eval_segformer_v7_fp32.json) vs [`training/eval_segformer_v8_fp32.json`](../training/eval_segformer_v8_fp32.json)):

| Benchmark / Metric | `v7` (11c) | **`v8` (10c, 2,953 Jev, 0 pseudo)** | Delta |
|---|---:|---:|---:|
| **`thai_test` (n=149)** `ratio_211_MAE_pp` | 8.43 pp | **7.32 pp** | **-1.11 pp** |
| ↳ `plate_group_mIoU` | 75.07% | 75.00% | -0.07% |
| ↳ `class_mIoU` | 50.52% | **62.40%** | **+11.88%** |
| ↳ `protein` / `carb` / `fruit` IoU | 80.76% / 46.54% / 80.79% | **82.33% / 50.66% / 85.39%** | **+1.57% / +4.12% / +4.60%** |
| ↳ `background` / `veg` IoU | 91.94% / 75.29% | 85.41% / 71.22% | -6.53% / -4.07% |
| ↳ `rice` / `egg` / `plant_protein` / **`liquid`** | 55.59% / 42.86% / 13.70% / 7.89% | **63.84% / 62.00% / 28.17% / 34.10%** | **+8.3% / +19.1% / +14.5% / +26.2%** |
| **`thai_daily_test` (n=110)** `ratio_211_MAE_pp` | 8.98 pp | **7.75 pp** | **-1.23 pp** |
| ↳ `plate_group_mIoU` / `class_mIoU` | 59.48% / 40.82% | **61.02% / 53.49%** | **+1.54% / +12.67%** |
| ↳ `egg` / `liquid` / `fruit` | 53.10% / 7.91% / 1.72% | **73.24% / 36.06% / 16.80%** | **+20.1% / +28.2% / +15.1%** |
| **`foodcal_test` (n=66)** `ratio_211_MAE_pp` | 4.25 pp | **3.33 pp** | **-0.92 pp (-22%)** |
| ↳ `plate_group_mIoU` / `background` IoU | 68.47% / 96.55% | **69.44% / 95.14%** | **+0.97%** |
| ↳ `protein` / `carb` / `veg` | 85.52% / 79.44% / 80.86% | **88.30% / 80.16% / 83.61%** | **+2.78% / +0.72% / +2.75%** |
| **`foodseg103_val` (n=2,135)** `plate_mIoU` / `class_mIoU` | 77.64% / 61.78% | 77.36% / **63.59%** | -0.28% / **+1.81%** |
| **`uecfoodpix_val` (n=1,000)** `food_IoU` | 83.24% | **86.36%** | **+3.12%** |
| **`nonfood` (300) / `thfood50` (50)** | 100.0% / 100.0% | **100.0% / 100.0%** | **100% intact** |

---

## 3. Exact Workflow for Continuing on Another Machine

### Step 0: Transfer Gitignored Files (Required on a New Machine!)
Git does **NOT** track `datasets_cache/` or `models/`. Before running training or SAM prepare on another PC, copy these from the source PC:
- `models/segformer_b2_v7.pt` (required for `PROPOSER=v7` and `v8` warm-start) and optionally `models/segformer_b2_v8.pt`
- `datasets_cache/` (contains `thfood50_train_{0..3}.parquet`, `thai_sam/{list*.json, *.jpg, *.npz}`, `thai_sam_test.parquet`, `thai_sam_val.parquet`, `foodcal_test.parquet`, `foodseg103_val.parquet`, `uecfoodpix_val.parquet`, `tiny_imagenet_val.parquet`, `tiny_nonfood_ids.json`, `thfood50_samples/`, `compiled_v3_train.parquet`)
- Ensure local HuggingFace cache has `nvidia/segformer-b2-finetuned-ade-512-512` and SAM 2.1 weights (or unset `HF_HUB_OFFLINE=1` for first download).

### Step 1: Scaling Data (`list8.json`, `list9.json`, ...)
1. Add `"list8.json"` / `"g8_"` to `LIST_FILES` & `sheet_title` in `training/sam_label.py`, `LIST_FILES` in `training/label_studio.py`, `"all"` in `training/jev_labeler.py`, and `load_sam_sr_maps()` in `training/build_v8_dataset.py`.
2. Sample unused `(shard, row)` pairs from `datasets_cache/thfood50_train_{0..3}.parquet` excluding all `(shard, row)` in `list.json`..`list7.json`, balanced across all 50 `R.THFOOD_DISHES` with `"split": "train"`.
3. Prepare SAM 2.1 masks + `v7` proposals (~5s/img on RTX 4060):
   ```powershell
   $env:PROPOSER="v7"; $env:HF_HUB_OFFLINE="1"
   python -u training/sam_label.py prepare datasets_cache/thai_sam/list8.json
   ```
4. **ALWAYS run a 10-image Jev sanity check first** and audit `prop==0 -> food` overrides + `border_frac` + soup `L` capture before scaling:
   ```powershell
   $env:TYPESAFE_API_KEY="<key_never_commit>"
   python -u training/jev_labeler.py --list list8.json --limit 10 --diverse --only-uncertain --image-workers 3 --workers 8
   ```
5. Scale Jev across the full batch (~0.5s/img with `--image-workers 3 --workers 8`):
   ```powershell
   python -u training/jev_labeler.py --list list8.json --diverse --only-uncertain --image-workers 3 --workers 8
   ```
   *(Optional visual spot-check: `python training/label_studio.py` -> `http://localhost:8765` -> filter `รอบ Jev ล่าสุด`.)*

### Step 2: Rebuild, Train, Export & Benchmark
```powershell
# 1. Rebuild thai_sam_train.parquet ONLY (NEVER overwrite frozen test sets)
python -u training/sam_label.py build --train-only

# 2. Build pure clean 10-class compiled_v8_train.parquet (0 pseudo-labels by default)
python -u training/build_v8_dataset.py

# 3. Train SegFormer-B2 v8 on GPU (~4.25 GB VRAM, ~15-21 min/epoch on RTX 4060)
python -u training/train_segformer_v8.py train

# 4. Export ONNX (auto-detects 10 classes) & run full benchmark
python -u training/export_onnx.py export models/segformer_b2_v8.pt v8 fp16
python -u training/evaluate.py models/segformer_v8_fp32.onnx public/models/segformer_v8.json
```

---

## 4. Planned Improvements & Next Optimization Ideas

Based on the `thai_test` confusion matrix diagnosis (`GT background -> liquid 4.9%–5.7%`, `GT background -> animal_protein 2.6%–3.4%`, `GT liquid/protein <-> vegetable`):

1. **Refine `CLASS_CRITERIA` in `training/jev_labeler.py` before scaling past 3,000 images:**
   - **Soup bowl rims & thin stir-fry oil (`bg -> liquid` `4.9%–5.7%`):** Clarify in `CLASS_CRITERIA["L"]` & `["b"]` that *white ceramic bowl interiors/rims, plate reflections, and thin oily glaze on stir-fries (`PadPakBung`, `FriedKale`, `PadYordMala`)* are `b` or `X`, NOT `L` (`L` is only distinct visible soup/broth/curry liquid pools).
   - **Empty seafood shells (`HoyKraeng`, `GoongPao`):** Reinforce in `CLASS_CRITERIA["b"]` & `["P"]` that *empty clam/cockle/shrimp shells* are `b`, NOT `P`.
   - **Green curry vs vegetables (`GaengKeawWan`):** Explicitly distinguish green coconut curry sauce (`L`) from solid vegetables/herbs (`V`).
2. **Tune `liquid` CE class weight** in `training/train_segformer_v8.py` (currently `1.35`): consider `1.15–1.20` now that `liquid` has ~3.9% clean training pixels, reducing liquid spillover onto white bowls.
3. **Training epochs & repeats when scaling to 5,000–10,000 unique Thai images:**
   - Drop `base_rep` from `3` to `1–2` and raise `EPOCHS` from `5` to `8–10`.
   - Expand `thai_sam_val.parquet` from `81` rows to `250–400` human-verified rows so best-checkpoint selection is less noisy.
4. **Knowledge Distillation (Final Polish — DO NOT do early):**
   - Only worthwhile *after* 5k–10k clean images are ready and a larger Teacher (`SegFormer-B4/B5` or TTA ensemble) beats `B2` by `+3–5% mIoU`; then distill soft logits down to `SegFormer-B1/B2` for fast iOS/Web inference.
5. **Optional Runtime Jev Context Gate:**
   - Keep `SegFormer` 100% offline-capable on iOS/Web; when online, optionally run **1 parallel Jev call** (`backend/decision.py`) to detect coarse dish presence (`L`, `R`, `E`, `F`, `W`) and mask impossible classes before `argmax`.

---

## 5. Critical Pitfalls & Rules ("จะได้ไม่พลาด")

- **NEVER commit `TYPESAFE_API_KEY` or `.env`** to git (always pass via ephemeral shell env var).
- **NEVER run `sam_label.py build` without `--train-only`** when iterating — otherwise it overwrites the frozen `thai_sam_test.parquet` (149) and `foodcal_test.parquet` (66) benchmarks.
- **ALWAYS use `PROPOSER=v7`** with `sam_label.py prepare` (not `v8` — `sam_label.py` expects 11-class `CODE_OF`).
- **NEVER relax `is_confident_outer_bg()` without a 10-image audit:** Sending large outer-border `prop==0` regions to Jev causes the yellow inner contour to frame the plate, tricking Jev into labeling the table/plate as food (previously crashed `foodcal_test` `background` IoU from `96% -> 45%`). Always verify `OUTER_BG_BAD_COUNT == 0` and `Class pixel % (valid)` `background >= 43%` before training.
- **Do NOT run `sam_label.py prepare` and `train_segformer_v8.py` simultaneously on an 8 GB GPU (RTX 4060)** — they will CUDA OOM. Queue them sequentially (SAM -> Jev -> build -> train -> export -> eval).
- **Active production model:** `public/models/model.json` still points to `v7`. Only switch Web/iOS to `v8` once you decide to ship it.
