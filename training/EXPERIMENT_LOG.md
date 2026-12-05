# KinWhy AI — Experiment Log (พัฒนาโมเดลเน้นอาหารไทยประจำวัน)

บันทึกการทดลองพัฒนาความแม่นยำของโมเดล SegFormer-B2 (11 classes → สัดส่วนจาน 2:1:1) โดยโฟกัสมื้ออาหารทั่วไปที่คนไทยกินประจำวัน (`thai_daily_test` 110 ภาพ จาก 37 เมนูหลัก และ `foodcal_test` 66 ภาพข้าวราดจานเดียว)

---

## 1. Benchmark Baselines (ก่อนปรับปรุง v7)

ประเมินด้วย `training/evaluate.py` (อัปเกรดเพิ่ม `thai_daily_test` 110 ภาพ, `foodcal_test` 66 ภาพ, และรองรับ `USE_TTA=1` แบบ flip ก่อน padding)

| Model | Size (MB) | TTA | Thai Test mIoU (149) | Thai Test 2:1:1 MAE (med) | Thai Daily mIoU (110) | Thai Daily 2:1:1 MAE (med) | FoodCal Test MAE (med) | CPU ms |
|---|---:|:---:|---:|---:|---:|---:|---:|---:|
| `v5_int8` *(live บนเว็บ)* | 54.7 | 0 | 73.81 | 9.36 (3.23) | 60.10 | 10.02 (3.23) | 4.65 (2.67) | 464.3 |
| `v5_fp32` | 110.8 | 0 | 74.26 | 9.38 (3.30) | **61.11** | 9.84 (3.40) | **4.24** (1.97) | 611.0 |
| `v6b_int8` | 54.7 | 0 | 73.23 | 9.91 (3.43) | 58.39 | 10.61 (3.55) | 4.75 (2.65) | 608.4 |
| `v6b_fp32` | 110.8 | 0 | 74.74 | 9.15 (3.13) | 59.09 | 9.83 (3.17) | 4.56 (2.68) | 543.4 |
| `v6b_fp32` + TTA | 110.8 | 1 | **75.48** | **9.04** (3.13) | 59.61 | **9.62** (3.60) | 4.32 (2.38) | 1094.0 |

### การวิเคราะห์จุดอ่อนจาก Baseline (`v5` / `v6b`)
1. **การสูญเสียจาก Dynamic INT8 บนเว็บ (`v6b_fp32` → `v6b_int8`)**:
   - `quantize_dynamic` แบบไม่ทำ shape pre-processing ทำให้ `thai_test` MAE แย่ลง **+0.76 pp** (9.15 → 9.91) และ `thai_daily_test` MAE แย่ลง **+0.78 pp** (9.83 → 10.61), `class_mIoU` ตกจาก 49.52 → 45.61
2. **คาร์โบไฮเดรต (`carb`) บนอาหารไทยยังต่ำมาก (IoU ~43–45%)**:
   - บน `thai_daily_test` (`v6b_fp32`): `rice` IoU = **45.77**, `other_starch` (เส้น/ก๋วยเตี๋ยว) IoU = **41.13**, `plant_protein` = **3.57**, `liquid` = **5.93**
3. **เมนูประจำวันที่ error สูงสุด (`v6b_fp32` worst daily dishes 2:1:1 MAE)**:
   - `Joke` (**36.2**), `KaiThoon` (**27.5**), `PadThai` (**22.2**), `FriedKale` (**21.1**), `TomKhaGai` (**21.0**), `MassamanGai` (**20.8**), `EggsStewed` (**17.1**), `KaiJeowMooSaap` (**16.9**)
4. **ปัญหาของชุดข้อมูลเดิม (`v6` vs `v6b`)**:
   - `v6` แย่ลงเพราะนำ `foodcal` ทั้งหมด 545 รูปมาคูณ 4x โดยในนั้นมี **280 รูปที่ยังไม่ได้รีวิว** ซึ่งมี label ผัก = **0.0%** และ ignore = 18.1% ทำให้ `veg` IoU ตกหนัก
   - ขณะที่ `foodcal` อีก **265 รูปที่รีวิวแล้ว** (`PadSeeEw` 102, `Somtam` 77, `PadThai` 49, `RadNa` 37) สะอาดมาก (ignore 3.4%, veg 22.95%, other_starch 16.04%) แต่ `v6b` ตัดทิ้งทั้งหมดเลยเสียข้อมูลผัดซีอิ๊ว/ผัดไทย/ส้มตำ/ราดหน้าไป
   - Pseudo-label 37% ของเทรน (`thfood50` 5,808 + `nutrition5k` 888) ยังมาจากโมเดลเก่า `v3` (`CONF_MIN=0.60`) และ flip TTA แบบกลับ tensor ที่ pad ไว้ (ทำให้ edge padding ย้ายไปด้านซ้าย) รวมถึง `DISH_ALLOWED_CODES` ห้ามข้าวใน `SonInLawEggs` (`EV`) และห้ามเนื้อสัตว์ใน `KaiJeowMooSaap` (`ERV`)

---

## 2. Step 2 — ทดสอบรูปแบบการ Export สำหรับเบราว์เซอร์ (ONNX)

ทดสอบบน `models/segformer_v6b_fp32.onnx` (ผลต้นฉบับ: Thai Test MAE **9.15**, Thai Daily MAE **9.83**, class mIoU **49.52**) เทียบ 3 วิธี:

| Variant | Size (MB) | CPU ms | Thai Test mIoU | Thai Test MAE (med) | Thai Daily mIoU | Thai Daily MAE (med) | FoodCal MAE | class mIoU |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `v6b_int8` (เดิม) | 54.69 | 608.4 | 73.23 | 9.91 (3.43) | 58.39 | 10.61 (3.55) | 4.75 | 45.61 |
| `int8_preproc` | 54.63 | 480.5 | 73.23 | 9.91 (3.43) | 58.39 | 10.61 (3.55) | 4.75 | 45.61 |
| **`fp16` (`keep_io_types=True`)** | **55.68** | 675.9 | **74.74** | **9.16** (3.20) | **59.09** | **9.84** (3.20) | **4.56** | **49.52** |
| `int8_static_qdq` (80 Thai cal) | 30.33 | **372.5** | 72.58 | 9.70 (3.33) | 57.95 | 10.33 (3.47) | 4.76 | 45.68 |

**ข้อสรุป Step 2:** เลือก **`fp16` (`keep_io_types=True`)** เป็นรูปแบบ export สำหรับเว็บ (`public/models/`):
- ขนาด **55.68 MB** (ใกล้เคียง `int8` เดิม 54.7 MB)
- รักษาความแม่นยำไว้ได้เกือบ 100% เทียบเท่า `fp32` (ลด MAE จาก 9.91 → **9.16** และ Thai Daily MAE จาก 10.61 → **9.84**, class mIoU 45.61 → **49.52**)
- อินพุต/เอาต์พุตยังเป็น `float32` ทำให้ `public/segmenter.worker.js` ใช้งานต่อได้ทันทีโดยไม่ต้องแก้โค้ดฝั่งเว็บ

---

## 3. Step 3 — สร้างชุดข้อมูล `compiled_v7_train.parquet` และ `thai_sam_val.parquet`

สคริปต์: `training/build_v7_dataset.py`
- แบ่ง `thai_sam_val.parquet`: **81 ภาพ (40 เมนู)** จาก `thai_sam_train` แบบ stratified โดยแยกขาดจาก `compiled_v7_train` และ `thai_sam_test`
- Zero leakage: ตัด `(shard, row)` ทั้งหมด **865 รายการ** (`test=150` + `val=81` + `train=634`) ออกจากการสุ่ม `thfood50_train_*.parquet`
- Pseudo-label ใหม่ด้วย teacher **`v6b`** + fixed unpadded flip TTA + `CONF_MIN = 0.72` + แก้ `DISH_ALLOWED_CODES` (`SonInLawEggs` ให้มี `R`, `KaiJeowMooSaap` ให้มี `P`, `Joke` ตัด `M` ออก)
- คัดเฉพาะ `foodcal` **265 ภาพที่รีวิวแล้ว** (`PadSeeEw`, `Somtam`, `PadThai`, `RadNa` ×2 = 530 แถว) และ **ตัด 280 ภาพที่ยังไม่รีวิวออกทั้งหมด**

**องค์ประกอบชุดเทรน `compiled_v7_train.parquet` (18,850 แถว):**
- `foodseg103`: 7,574 (4,982 + 2,592 rare repeats)
- `thfood50`: 5,679 (ข้ามไป 81 ภาพที่ไม่ผ่านเกณฑ์; mean ignored 7.8%)
- `thai_sam`: 3,603 (634 ภาพสะอาด ×5 + 433 weak-class repeats)
- `nonfood`: 800
- `nutrition5k`: 664 (ข้ามไป 224 ภาพ)
- `foodcal` (reviewed only): 530
- Mean ignored pixels รวม: **3.13%**
- สัดส่วนพิกเซลแต่ละคลาส: `background` 51.52%, `animal_protein` 16.36%, `vegetable` 13.79%, `other_starch` 4.84%, `rice` 3.66%, `egg` 2.57%, `fruit` 2.29%, `liquid` 1.80%, `sweets` 1.74%, `mixed_dish` 1.02%, `plant_protein` 0.40%

---

## 4. Step 4 — เทรน `segformer_b2_v7`

สคริปต์: `training/train_segformer_v7.py`
- Config: Warm-start จาก `segformer_b2_v6b.pt` + Model EMA (`decay=0.996`), `bs=4×3` (effective 12), `5 epochs`, `OneCycleLR(backbone=3e-5, heads=2e-4)`, `weight_decay=0.02`, loss รวม class-weighted CE + Dice + 6-group 2:1:1 `(NLL + Dice)` + food BCE
- Augmentation สำหรับภาพกล้องทั่วไป: H/V flip, rotation ±20°, multi-scale crop/resize 368–560, brightness/contrast/color, RGB color-temperature jitter, mild blur / JPEG artifacts
- *หมายเหตุสำคัญสำหรับ `[epoch 0]`:* ชุด `thai_sam_val.parquet` (81 ภาพ) เคยอยู่ในชุดเทรนของ `v6b` มาก่อน แต่ถูกแยกออกขาดจากชุดเทรนของ `v7` แล้ว ดังนั้นคะแนนของ `v6b` ใน epoch 0 จึงสูงกว่าปกติเพราะเคยเห็นภาพชุดนี้ตอนเทรน ส่วน `foodseg103_val` (500 ภาพ) ไม่เคยเห็นทั้งสองโมเดล

| Epoch | Train Loss | Kind (Best) | Thai Val Core4 mIoU | Thai Val 2:1:1 MAE (med) | FoodSeg103 Val mIoU (500) | Non-food Reject | Composite Score |
|---:|---:|:---:|---:|---:|---:|---:|---:|
| 0 *(v6b init)* | — | init | 86.76 | 2.96 (1.67) | 77.21 | 100.0% | 65.963 |
| 1 | 0.8265 | ema | 85.58 | 3.20 (2.07) | 77.82 | 100.0% | 65.227 |
| 2 | 0.7695 | ema | 85.76 | 3.21 (1.90) | 77.89 | 100.0% | 65.327 |
| **3** *(saved)* | 0.7215 | **ema** | **85.85** | **3.16** (1.87) | **78.08** | **100.0%** | **65.513** |
| 4 | 0.6811 | raw | 85.76 | 3.32 (2.00) | 78.40 | 100.0% | 65.340 |
| 5 | 0.6644 | ema | 85.51 | 3.34 (1.80) | **78.61** | 100.0% | 65.258 |

- **Checkpoint ที่เลือก:** **Epoch 3 EMA** → `models/segformer_b2_v7.pt` (`score = 65.513`, FoodSeg103 val ขยับขึ้นต่อเนื่องจาก 77.21 → **78.08** ที่ ep3 และ **78.61** ที่ ep5)
- VRAM สูงสุด: **4.25 GB** (รันเสถียร ~21 นาที/epoch)

---

## 5. Step 5 — Post-Hoc Calibration, Export (`fp32` + `fp16`), และวัดผลเต็มรูปแบบ

1. **Logit Bias Calibration (`training/calibrate_bias.py`)** บน `thai_sam_val` (81 ภาพ) + `foodseg103_val` (500 ภาพ):
   - Baseline val: `thai_val MAE = 3.165`, `mIoU = 80.72` | `fs_val mIoU = 78.08`
   - Best offset candidate ลด MAE ได้ `0.157 pp` (`3.165 → 3.007`) ซึ่งต่ำกว่าเกณฑ์ `0.30 pp` → **ไม่ apply bias (ใช้ checkpoint `segformer_b2_v7.pt` ตรงๆ)**
2. **Export (`training/export_onnx.py`):**
   - `models/segformer_v7_fp32.onnx`: **110.8 MB**
   - `public/models/segformer_v7_fp16.onnx`: **55.7 MB** (`public/models/segformer_v7.json`)
3. **ผลทดสอบบนชุด Test อาหารไทย (`thai_test` 149 ภาพ, `thai_daily_test` 110 ภาพ, `foodcal_test` 66 ภาพ):**

| Model | Size (MB) | TTA | Thai Test mIoU | Thai Test MAE (med) | Thai Daily mIoU | Thai Daily MAE (med) | FoodCal MAE (med) | class mIoU (Thai) | rice IoU (Daily) |
|---|---:|:---:|---:|---:|---:|---:|---:|---:|---:|
| `v5_int8` *(live เดิม)* | 54.7 | 0 | 73.81 | 9.36 (3.23) | **60.10** | 10.02 (3.23) | 4.65 (2.67) | 42.21 | 44.71 |
| `v6b_int8` | 54.7 | 0 | 73.23 | 9.91 (3.43) | 58.39 | 10.61 (3.55) | 4.75 (2.65) | 45.61 | 44.70 |
| `v6b_fp32` | 110.8 | 0 | 74.74 | 9.15 (3.13) | 59.09 | 9.83 (3.17) | 4.56 (2.68) | 49.52 | 45.77 |
| `v7_fp32` | 110.8 | 0 | **75.07** | **8.43** (**2.73**) | 59.48 | **8.98** (**2.63**) | 4.25 (2.37) | **50.52** | **50.99** |
| **`v7_fp16`** *(เว็บ)* | **55.7** | 0 | **75.07** | **8.44** (**2.73**) | 59.48 | **8.98** (**2.63**) | **4.24** (2.37) | **50.51** | **50.99** |
| `v7_fp32` + TTA | 110.8 | 1 | 75.06 | 8.47 (3.47) | 59.55 | 8.87 (3.15) | 4.12 (2.18) | 51.25 | 50.75 |

**จุดเด่นของ `v7_fp16` เทียบ `v5_int8` (live เดิม) และ `v6b_fp32`:**
- **`thai_daily_test` MAE ลดจาก 10.02 → 8.98 pp (`-1.04 pp`)**, ค่า median ลดจาก **3.23 → 2.63 pp**!
- **`thai_test` MAE ลดจาก 9.36 → 8.44 pp (`-0.92 pp`)**, ค่า median ลดจาก **3.23 → 2.73 pp**!
- **`rice` IoU (Daily)** พุ่งจาก **44.71 → 50.99 (`+6.28 pp`)**, `carb` (Daily) **42.55 → 46.42**, `protein` (Daily) **75.03 → 78.67**, `plant_protein` **1.45 → 13.70**!
- **`foodcal_test` MAE** ลดจาก **4.65 → 4.24 pp**, `egg` IoU **61.95 → 75.45**, `liquid` IoU **13.54 → 52.41**!
- `v7_fp16` แม่นยำเท่า `v7_fp32` แทบทุกจุด (ต่างกัน ≤ 0.01 pp) ในขนาดไฟล์เพียง **55.7 MB**!
- *หมายเหตุ `USE_TTA=1`:* ไม่ได้ช่วยให้ `thai_test` ดีขึ้น (`8.47` vs `8.43`, median แย่ลงเป็น `3.47`) และช้าลง 2x จึงไม่เปิดเป็นค่าเริ่มต้นใน backend

### Full Evaluation เทียบทุกเวอร์ชัน (`eval_segformer_v7_fp32.json`)

| Model | Thai Test mIoU (149) | Thai Test MAE (med) | Thai Daily MAE (110) | FoodCal MAE (66) | FoodSeg103 mIoU (2,135) | FoodSeg103 MAE (med) | FoodSeg103 cls mIoU | UECFoodPix food IoU (1,000) | Non-food Reject | THFOOD-50 Food Recall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `v4_fp32` | 71.09 | 10.66 (3.53) | — | — | 77.14 | 8.07 (2.47) | 61.30 | 81.82 | 100.0% | 100.0% |
| `v5_int8` *(live เดิม)* | 73.81 | 9.36 (3.23) | 10.02 (3.23) | 4.65 (2.67) | — | — | — | — | — | — |
| `v5_fp32` | 74.26 | 9.38 (3.30) | 9.84 (3.40) | 4.24 (1.97) | 77.01 | 8.14 (2.60) | 61.47 | 82.33 | 100.0% | 100.0% |
| `v6b_fp32` | 74.74 | 9.15 (3.13) | 9.83 (3.17) | 4.56 (2.68) | 71.24 *(train log)* | — | 60.43 | — | 100.0% | 100.0% |
| **`v7_fp16`** *(เว็บใหม่)* | **75.07** | **8.44** (**2.73**) | **8.98** (**2.63**) | **4.24** (2.37) | — | — | — | — | **100.0%** | **100.0%** |
| **`v7_fp32`** *(server)* | **75.07** | **8.43** (**2.73**) | **8.98** (**2.63**) | 4.25 (2.37) | **77.64** | **7.72** (**2.40**) | **61.78** | **83.24** | **100.0%** | **100.0%** |

*(หมายเหตุ: `v6b` `FoodSeg103 mIoU` ใน `eval_v6b_foodseg103_full.json` วัดแบบ 6-group `group_mIoU` = 71.24; ส่วน `v4`, `v5`, `v7` ใช้ 5-group `plate_group_mIoU` จาก `evaluate.py` ที่ `v7_fp32` ได้ **77.64** สูงสุดตั้งแต่เริ่มโปรเจกต์)*

### การเปลี่ยนแปลงรายเมนูอาหารไทยประจำวัน (`v5_int8 → v7_fp16`, `perdish_v7.log`)
- **ความสับสน `rice` vs `animal_protein` ลดฮวบ:**
  - พิกเซลที่ทายว่าเป็น `rice` แล้วเป็น `rice` จริงเพิ่มจาก **67.1% → 77.0%** (และที่เคยเอาหมูสับ/เนื้อสัตว์มาทายผิดเป็นข้าวลดจาก **12.4% → 3.0%**)
  - พิกเซลเนื้อสัตว์ (`animal_protein`) ทายถูกเพิ่มจาก **86.5% → 89.7%**
- **เมนูที่แม่นขึ้นโดดเด่น (2:1:1 MAE):**
  - `KuaKling`: 23.7 → **2.1** (`-21.6 pp`)
  - `BitterMelonSoup`: 21.7 → **4.1** (`-17.6 pp`)
  - `KaiJeowMooSaap`: 17.0 → **1.3** (`-15.7 pp`)
  - `KhaoMokGai`: 21.2 → **5.8** (`-15.4 pp`)
  - `Somtam`: 8.1 → **1.2** (`-6.9 pp`)
  - `KaoManGai`: 8.8 → **3.7** (`-5.1 pp`)
  - `KkaoKlukKaphi`: 11.0 → **7.1** (`-3.9 pp`)
  - `PhatKaphrao`: 8.2 → **5.3** (`-2.9 pp`)
  - `TomYumGoong`: 5.4 → **3.0** (`-2.5 pp`)
  - `PadThai`: 22.2 (`v6b`) → **17.9**

---

## 6. Step 6 — Promote โมเดลและผลตรวจสอบระบบ

- **Promote โมเดลใหม่บนเว็บ:** อัปเดต `public/models/model.json` ให้ชี้ไปที่ `public/models/segformer_v7_fp16.onnx` (`55.7 MB`, version `v7`) และมี `models/segformer_v7_fp32.onnx` (`110.8 MB`) สำหรับ `backend/inference.py` แล้ว
- **Verification:**
  - `tests/test_nutrition.py` + `tests/test_plate_js.py`: **12/12 PASSED**
  - Smoke test `backend.inference.get_segmenter()` และ `segformer_v7_fp16.onnx` บนภาพอาหารไทยจริง: ผ่านครบถ้วน

## ไฟล์ที่สร้างและแก้ไข
- **แก้ไข:** `training/evaluate.py`, `public/models/model.json`
- **สร้างใหม่:** `training/export_onnx.py`, `training/build_v7_dataset.py`, `training/train_segformer_v7.py`, `training/calibrate_bias.py`, `training/EXPERIMENT_LOG.md`, `training/train_v7.log`, `training/perdish_v7.log`, `training/eval_segformer_v7_fp32.json`, `models/segformer_b2_v7.pt`, `models/segformer_b2_v7_history.json`, `models/segformer_v7_fp32.onnx`, `public/models/segformer_v7_fp16.onnx`, `public/models/segformer_v7.json`, `datasets_cache/thai_sam_val.parquet`, `datasets_cache/compiled_v7_train.parquet`

## แนวทางต่อยอดในรอบถัดไป (v8)
1. **แก้จุดอ่อนที่เหลืออยู่ (`Joke` 32.2, `KaiThoon` 28.1, `EggsStewed` 20.7, `TomKhaGai` 24.6, `MassamanGai` 20.8):**
   - จาก confusion matrix ของ `v7`: พิกเซลที่ทายว่าเป็น `rice` มี **16.8% เป็น `egg`** (ไข่ตุ๋น/ไข่พะโล้/ไข่ในโจ๊ก) และพิกเซล `rice` จริง **29.3% ยังหลุดเป็น `background`** (โจ๊กขาว/ข้าวในชามขาว) ควรเพิ่มตัวอย่าง `Joke`, `KaiThoon`, `EggsStewed` และ `PadThai` ที่ตรวจ label ด้วย SAM มือเพิ่มอีก ~50–100 ภาพ
2. **เก็บภาพจริงจากกล้องมือถือและกล้องห้อยคอ:** ภาพจาก THFOOD-50 ส่วนใหญ่จัดแสงสวย ควรเก็บภาพอาหารตามสั่ง/ข้าวแกง/ก๋วยเตี๋ยวในชีวิตประจำวันจากกล้องจริง ~100–200 ภาพ มาทำ SAM label เป็นทั้ง test set จริงและชุด fine-tune
3. **Knowledge Distillation (`SegFormer-B4 → SegFormer-B2`):** เทรนครู `B4` แล้ว distill logits ลง `B2` เพื่อเพิ่มความแม่นในขนาดโมเดล 55 MB เท่าเดิม
4. **ตรวจเช็กบนเบราว์เซอร์จริง (`onnxruntime-web` WASM):** ทดสอบเปิดหน้าเว็บจริง (เช่น `npx vercel` preview หรือ local server) เพื่อยืนยันว่า `onnxruntime-web@1.20.1` โหลด `segformer_v7_fp16.onnx` ใน Web Worker ได้ราบรื่นบนอุปกรณ์จริง






