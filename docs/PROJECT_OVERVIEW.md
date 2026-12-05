# KinWhy AI — ภาพรวมโปรเจกต์ (Project Overview & Technical Architecture)

> **KinWhy AI** — ระบบวิเคราะห์โครงสร้างมื้ออาหารจากภาพถ่ายด้วย Computer Vision ที่ออกแบบมาเพื่อแก้ปัญหาการคุมอาหารในชีวิตประจำวันของคนไทย โดยเน้นความซื่อสัตย์ทางวิทยาศาสตร์ (**Honest Precision**) มากกว่าการเดาตัวเลขแคลอรีและกรัมแบบคลุมเครือ

---

## 1. โปรเจกต์นี้คืออะไร และมีไว้ทำไม

**KinWhy AI** คือเว็บแอปพลิเคชัน (PWA) และระบบกล้องห้อยคออัจฉริยะที่ให้ผู้ใช้ถ่ายภาพอาหาร 1 มื้อ แล้วจำแนกองค์ประกอบทุกพิกเซลในจานออกเป็น **หมู่อาหารหลัก** เพื่อวัดสัดส่วนพื้นที่จริงบนจานเทียบกับมาตรฐานสากลและกรมอนามัย (เช่น **จานสุขภาพ 2:1:1** — ผัก 2 ส่วน : ข้าว-แป้ง 1 ส่วน : โปรตีน 1 ส่วน)

### ปัญหาที่ต้องการแก้ไข
1. **วิกฤตโรค NCDs ในไทย:** เบาหวาน ความดันโลหิตสูง และไขมันในเลือดสูงส่วนใหญ่ไม่ได้เกิดจากการขาดโปรตีน 5 กรัม แต่เกิดจาก **โครงสร้างมื้ออาหารเพี้ยนหนัก** (ข้าว-แป้งล้นจาน ผักน้อยเกินไป)
2. **Calorie-Counting Burnout:** แอปนับแคลอรีส่วนใหญ่บังคับให้ผู้ใช้ค้นหาชื่อเมนู ชั่งน้ำหนัก หรือกรอกข้อมูลเองทุกมื้อ ทำให้ผู้ใช้กว่า 80% เลิกใช้ภายใน 1–2 สัปดาห์
3. **False Precision (ความแม่นยำจอมปลอม):** การถ่ายภาพ 2 มิติภาพเดียวแล้วเคลมว่า *"จานนี้มีโปรตีน 27.4 กรัม, 512 kcal"* ขัดกับหลักฟิสิกส์ เพราะกล้องไม่สามารถมองทะลุความหนาแน่นเนื้อสัตว์ ปริมาณน้ำมันที่ผัด หรือน้ำตาลในซอสได้ แอปนับแคล AI ทั่วไปจึงมีความคลาดเคลื่อนถึง 20–40%

### ปรัชญาหลัก: *Honest Precision ชนะ False Precision*
- **วัดเฉพาะสิ่งที่กล้องมองเห็นได้จริง (Visible Plate-Area Ratio):** ระบายสีพิกเซลให้ผู้ใช้เห็นหลักฐานชัดเจนว่าตรงไหนคือผัก ข้าว-แป้ง หรือโปรตีน
- **ลดภาระทางความคิด (Zero Cognitive Load):** ไม่ต้องชั่ง ไม่ต้องจำตัวเลขแคลอรี แค่ดูสมดุลสายตาจากจานอาหารและ "งบดุลสะสมรายวัน"

---

## 2. Target Audience & Product Positioning

| กลุ่มเป้าหมาย | บทบาทในระบบ | Pain Point & Value Proposition |
|---|---|---|
| **Primary Target:** ผู้ป่วย/กลุ่มเสี่ยง NCDs ระยะเริ่มต้น, ผู้สูงอายุ และ **ผู้ดูแล (Caregivers / ลูกหลาน)** | กลุ่มลูกค้าหลัก (และ B2B2C ผ่านคลินิก/โรงพยาบาล) | แพทย์และนักโภชนาการไทยสอนคนไข้ด้วยสูตร **จาน 2:1:1** จริงในโรงพยาบาลอยู่แล้ว ผู้สูงอายุกดบันทึกแอปนับแคลไม่เป็น ส่วนลูกหลานต้องการรู้ว่าพ่อแม่กินผักพอหรือไม่/แป้งเกินหรือเปล่า |
| **Secondary Target:** วัยทำงานและนักศึกษา **"สายเบื่อการนับแคล"** | กลุ่มผู้ใช้ Mass ผ่าน Web PWA ฟรี | เคยลองแอปนับแคลแล้วท้อ ใช้ Web PWA ที่เปิดจากเบราว์เซอร์ได้ฟรี รูปไม่ออกจากเครื่อง ช่วยสร้างฐานผู้ใช้และข้อมูล |

### ทำไมต้องมี Hardware (กล้องห้อยคอ ESP32-S3) ร่วมกับ Web/App?
- **แก้ปัญหา Retention Drop-off หลังวันที่ 14:** ข้อจำกัดของแอปถ่ายรูปอาหารทุกตัวคือผู้ใช้มักลืมถ่ายก่อนกิน หรือขี้เกียจหยิบมือถือมาปลดล็อกเปิดแอป
- **Zero-Friction Passive Logging:** อุปกรณ์ห้อยคอ/ติดเสื้อแบบ **Thin Capture Node** (กดปุ่มเดียวถ่ายแล้วส่ง) ออกแบบมาเฉพาะสำหรับผู้สูงอายุและผู้ป่วยที่หยิบมือถือไม่ถนัด โดยไม่เอา AI หนักๆ ลงบอร์ด แต่ส่งภาพขนาดเล็ก (~30–60 KB) ไปประมวลผลบน Cloud แล้วแสดงผลให้ Caregiver / แพทย์ดูทันที

### จุดต่างจากแอปนับแคล AI ทั่วไป
1. **On-Device AI (ต้นทุน API = 0 บาท/รูป):** โมเดลขนาด **55.7 MB** รันบนเบราว์เซอร์ได้โดยตรง ไม่เสียค่า token รายมื้อแบบการใช้ VLM/LLM ทั่วไป
2. **Privacy by Design:** ภาพอาหารในบ้านไม่ถูกส่งออกนอกอุปกรณ์ (สำหรับเว็บ PWA) และไม่มีการเก็บภาพลงฐานข้อมูลบน Cloud Server
3. **Visual Proof:** แสดงหน้ากากสีทับบนภาพจานจริง ตรวจสอบความน่าเชื่อถือได้ทันที

---

## 3. หลักโภชนาการและการคำนวณคะแนน (Nutrition & Scoring Algorithm)

ระบบเชื่อมโยงคลาสจากโมเดลเข้ากับ **อาหารหลัก 5 หมู่ (กระทรวงสาธารณสุข)** และ **เกณฑ์สัดส่วนจานที่มีงานวิจัยรองรับ**:

### 3.1 การจัดการหมู่อาหาร
- **หมู่ 1 โปรตีน:** `animal_protein` (เนื้อสัตว์/ปลา/อาหารทะเล), `egg`, `plant_protein` (เต้าหู้/ถั่ว)
- **หมู่ 2 คาร์โบไฮเดรต:** `rice`, `other_starch` (เส้น/ขนมปัง/มันฝรั่ง), `sweets`
- **หมู่ 3 ผัก:** `vegetable`
- **หมู่ 4 ผลไม้:** `fruit` *(รายงานแยกเป็น % ของอาหารทั้งหมด ไม่นำไปหารในสัดส่วนจานหลักตามหลัก 2:1:1)*
- **หมู่ 5 ไขมัน:** มองไม่เห็นเป็นพื้นที่ในภาพ 2D จึงไม่หลอกวัดจากพื้นที่ภาพ *(ซื่อสัตย์ต่อข้อจำกัดทางฟิสิกส์)*
- **อาหารคลุก (`mixed_dish`) และน้ำซุป (`liquid`):** `liquid` แยกเป็นสัดส่วนน้ำซุป ไม่นับรวมในพื้นที่จาน; `mixed_dish` (เช่น ข้าวผัด) แบ่งสัดส่วนมาตรฐาน `[carb: 0.65, protein: 0.25, veg: 0.10]`

### 3.2 เป้าหมายสัดส่วนจาน 3 โปรไฟล์ (สำหรับแผนอัปเกรดวัน Pitch)

| โปรไฟล์ | สัดส่วน ผัก : แป้ง : โปรตีน | กลุ่มผู้ใช้งาน | แหล่งอ้างอิงทางการแพทย์ |
|---|---|---|---|
| **Standard / Diabetes / Older Adults** | **2 : 1 : 1** (`50% : 25% : 25%`) | คนทั่วไป, ผู้ป่วยเบาหวาน/ก่อนเบาหวาน, ผู้สูงอายุ | กรมอนามัย/สสส., ADA Diabetes Plate Method (2025), Harvard Healthy Eating Plate, Tufts MyPlate for Older Adults |
| **Active / Moderate Training** | **1.5 : 1.5 : 1** (`37.5% : 37.5% : 25%`) | คนออกกำลังกายประจำ, วัยทำงานที่ใช้แรง | USOPC & UCCS Athlete's Plate® |
| **Hard Training / Endurance** | **1 : 2 : 1** (`25% : 50% : 25%`) | นักกีฬาวันซ้อมหนัก/วันแข่ง | USOPC & UCCS Athlete's Plate® (Hard Day) |

### 3.3 สูตรคำนวณคะแนนและแนวคิด Daily Cumulative Balance
เมื่อได้สัดส่วนพื้นที่จริงบนจาน `(veg, carb, protein)` ที่รวมกันได้ `100%` เทียบกับเป้าหมาย `(T_veg, T_carb, T_protein)`:

```text
diff  = |veg - T_veg| + |carb - T_carb| + |protein - T_protein|
score = round(max(0, 100 * (1 - diff / 150)))
```
- **ความถูกต้องทางคณิตศาสตร์ของตัวหาร `150`:** สูตรนี้ใช้ได้กับทั้ง 3 โปรไฟล์ (`50:25:25`, `37.5:37.5:25`, `25:50:25`) เพราะสัดส่วนเป้าหมายที่ต่ำที่สุดในทุกโปรไฟล์คือ `25%` เหมือนกัน ทำให้ค่าความต่างรวมสูงสุดที่เป็นไปได้เท่ากับ $2 \times (100 - 25) = 150$ พอดีทุกโปรไฟล์
- **Weighted Daily Cumulative Balance (งบดุลสะสมรายวันแบบถ่วงน้ำหนัก):** เปลี่ยนจากการตัดสินแค่ "มื้อเดียว" เป็นการสะสมทั้งวันโดยถ่วงน้ำหนักขนาดมื้อ (**มื้อหลัก = 1.0**, **มื้อเล็ก/ของว่าง = 0.35**) เพื่อป้องกันไม่ให้ของว่างชิ้นเล็ก (เช่น ไข่ต้ม 1 ฟอง = โปรตีน 100%) ไปดึงสัดส่วนทั้งวันเท่ากับข้าวมื้อใหญ่ พร้อมปุ่มเลือก 1 แตะบนเว็บและระบบแยกอัตโนมัติในโหมด Cloud

---

## 4. สถาปัตยกรรมโมเดล AI, Layers และ Algorithm

ระบบ AI แบ่งการทำงานเป็น 2 โหมดที่สอดคล้องกัน:
- **โหมด On-Device (Web PWA / Offline):** รัน `SegFormer-B2 v7` (`public/models/segformer_v7_fp16.onnx`) ในเบราว์เซอร์ 100% ต้นทุน **0 บาท/รูป** รูปไม่ออกจากเครื่อง *(หมายเหตุ: ต้องทดสอบ WASM FP16 บน iPhone Safari จริง โดยมี `int8_static_qdq` ขนาด `30.3 MB` เป็น fallback กรณี Safari ช้าหรือ memory เต็ม)*
- **โหมด Cloud / Wearable (`ESP32-S3-CAM → FastAPI`):** รัน **`SegFormer-B2 v7` ขนานกับ Vision Decision Layer** (`backend/decision.py` via `asyncio.gather`, `timeout=1.2s`) เพื่อให้ความเร็วรวมเท่ากับ $\max(T_{\text{SegFormer}}, \min(T_{\text{Decision}}, 1.2\text{s}))$ โดย Decision Layer (เช่น Jev ของ Typesafe AI หรือ Gemini 2.5 Flash-Lite) ช่วย 2 เรื่องที่ SegFormer ยังมีจุดอ่อน:
  1. **Out-of-Distribution (OOD) Food Guard:** คัดกรองภาพถ่ายจริงจากกล้องห้อยคอ (โต๊ะไม้ จานเปล่า แก้วกาแฟ มือคน) ที่อยู่นอกเหนือชุด non-food ของ Tiny-ImageNet
  2. **Main Meal vs Snack Classification:** แยกบริบทว่าเป็นมื้อหลัก (`weight 1.0`) หรือของว่าง (`weight 0.35`) อัตโนมัติ หากไม่มีเน็ตหรือช้าเกิน `1.2s` ระบบจะ Fallback กลับไปใช้ `SegFormer` ทันทีโดยไม่กระทบเดโม

### 4.1 โครงสร้าง Layers (`FoodSegV3` ใน `training/train_segformer_v3.py`)

```
Input Image (1 × 3 × 512 × 512, RGB ImageNet-Normalized)
  │
  ▼
[Backbone: Mix Vision Transformer (MiT-B2)]
  ├─ Stage 1: Overlapped Patch Merging (k=7, s=4) + Efficient Self-Attn + Mix-FFN → (B,  64, 128, 128) [stride 4]
  ├─ Stage 2: Overlapped Patch Merging (k=3, s=2) + Efficient Self-Attn + Mix-FFN → (B, 128,  64,  64) [stride 8]
  ├─ Stage 3: Overlapped Patch Merging (k=3, s=2) + Efficient Self-Attn + Mix-FFN → (B, 320,  32,  32) [stride 16]
  └─ Stage 4: Overlapped Patch Merging (k=3, s=2) + Efficient Self-Attn + Mix-FFN → (B, 512,  16,  16) [stride 32]
        │                                                       │
        ▼ (Multi-Scale Feature Fusion: Stages 1–4)              ▼ (Stage 4 Global Pooling)
[Head 1: All-MLP Semantic Decode Head]                 [Head 2: Food vs Non-Food Gate Head]
  ├─ Linear projection (C_i → 768) + Bilinear 4x         ├─ Concat([GlobalAvgPool, GlobalMaxPool]) → (B, 1024)
  ├─ Concat (3072-d) → Linear Fuse (768-d)               ├─ Linear(1024 → 256) + LayerNorm + SiLU + Dropout(0.2)
  └─ Conv2d 1×1 Classifier → seg_logits (B, 11, 128, 128)└─ Linear(256 → 1) → food_logit (B, 1)
```

- **11 Semantic Classes (`CLASSES_V3`):** `0: background`, `1: rice`, `2: other_starch`, `3: animal_protein`, `4: egg`, `5: plant_protein`, `6: vegetable`, `7: fruit`, `8: mixed_dish`, `9: sweets`, `10: liquid`

### 4.2 Inference Preprocessing & Post-Processing Algorithm
ขั้นตอนใน [public/segmenter.worker.js](../public/segmenter.worker.js) และ [backend/inference.py](../backend/inference.py) ตรงกัน 100%:
1. **Aspect-Preserving Resize:** ย่อ/ขยายให้ด้านยาวเท่ากับ `512 px` (`nw, nh`), Normalize ด้วยค่าเฉลี่ยและส่วนเบี่ยงเบนมาตรฐาน ImageNet
2. **Edge Padding:** เติมขอบด้านขวาและด้านล่างแบบ replicate edge ให้ครบ `512 × 512` (ไม่บิดสัดส่วนอาหาร)
3. **Crop & Argmax:** รัน ONNX ได้ `seg_logits` ขนาด `11 × 128 × 128` แล้วตัดเฉพาะพื้นที่ภาพจริง `[:round(nh/4), :round(nw/4)]` ก่อนทำ `argmax` เลือกคลาสต่อพิกเซล
4. **Speck Removal (`SPECK = 0.003`):** คลาสใดที่มีพื้นที่น้อยกว่า `0.3%` ของภาพจะถูกปัดเป็น `background` เพื่อตัด noise
5. **Food Gate:** ถือว่าเป็นภาพอาหารก็ต่อเมื่อ `sigmoid(food_logit) >= 0.5` **และ** พื้นที่อาหาร (`foodCoverage`) `>= 2%` ของภาพ
6. **Overlay Rendering:** ระบายสีตามกลุ่มหมู่อาหารลง RGBA PNG แล้วขยาย 4× แบบ Bilinear ให้ขอบ mask เนียน

### 4.3 กระบวนการเทรน `v7` (เน้นอาหารไทยประจำวัน)
- **ชุดข้อมูลเทรน (`compiled_v7_train.parquet`, 18,850 แถว):**
  - `FoodSeg103` (7,574 แถว, Human-labeled + repeat rare classes)
  - `THFOOD-50` (5,679 แถว, re-pseudo-labeled ด้วย teacher `v6b` + fixed flip TTA + `CONF_MIN=0.72` + แก้ไข dish priors โดยตัดข้อมูล test/val/train ของ SAM ออกทั้งหมดเพื่อ Zero Leakage)
  - `thai_sam` (3,603 แถว: ภาพอาหารไทย 634 ภาพที่แบ่ง region ด้วย **SAM 2.1** และตรวจมือทุก region ทำซ้ำ 5x + เน้นคลาสอ่อน)
  - `FoodCal Reviewed Only` (530 แถว: คัดเฉพาะ 265 ภาพที่รีวิวมือแล้ว ได้แก่ `PadSeeEw`, `Somtam`, `PadThai`, `RadNa` และตัด 280 ภาพที่ยังไม่รีวิวออก)
  - `Nutrition5k` (664 แถว) + `Tiny-ImageNet Non-Food` (800 แถว)
- **Composite Loss (`training/train_segformer_v7.py`):**
  `Weighted Cross-Entropy (label_smoothing=0.03)` + `0.5 × Class Dice` + `0.4 × (6-Group 2:1:1 NLL + Group Dice)` + `0.4 × Food-Gate BCE`
- **Training & Export:** Warm-start จาก `v6b`, Model EMA (`decay=0.996`), Camera Augmentations (H/V flip, rotation ±20°, multi-scale crop 368–560, lighting/color-temp jitter, blur/JPEG), และ Export เป็น **FP16 ONNX (`keep_io_types=True`)** ขนาด **55.7 MB** ที่รักษาความแม่นยำเท่า `FP32` (แทน `quantize_dynamic` เดิมที่เคยทำให้ accuracy ตก ~0.7–1.5 pp)

### 4.4 ผลการวัดประสิทธิภาพ (Verified Benchmarks)

| Model | Size (MB) | Thai Daily MAE (110 ภาพ) | Thai Test mIoU / MAE (149) | FoodCal MAE (66) | FoodSeg103 mIoU / MAE (2,135) | UECFoodPix IoU (1,000) | Non-food Reject |
|---|---:|---:|---:|---:|---:|---:|---:|
| `v4_fp32` | 110.8 | — | 71.09 / 10.66 | — | 77.14 / 8.07 | 81.82 | 100.0% |
| `v5_int8` *(เว็บเดิม)* | 54.7 | 10.02 (med 3.23) | 73.81 / 9.36 | 4.65 | — | — | — |
| `v5_fp32` | 110.8 | 9.84 (med 3.40) | 74.26 / 9.38 | 4.24 | 77.01 / 8.14 | 82.33 | 100.0% |
| `v6b_fp32` | 110.8 | 9.83 (med 3.17) | 74.74 / 9.15 | 4.56 | — | — | 100.0% |
| **`v7_fp16`** *(เว็บใหม่)* | **55.7** | **8.98** (**med 2.63**) | **75.07 / 8.44** | **4.24** | — | — | **100.0%** |
| **`v7_fp32`** *(server)* | 110.8 | **8.98** (**med 2.63**) | **75.07 / 8.43** | 4.25 | **77.64 / 7.72** | **83.24** | **100.0%** |

---

## 5. Tech Stack ทั้งหมดของโปรเจกต์

| เลเยอร์ | เทคโนโลยีที่ใช้ | รายละเอียดในโปรเจกต์ |
|---|---|---|
| **Web Frontend / PWA** | Vanilla JS (ES Modules), HTML5, CSS3 (Liquid Glass), IndexedDB, Service Worker | `public/` (`app.js`, `styles.css`, `sw.js`, `manifest.webmanifest`, `lib/store.js`, `lib/plate.js`) Deploy บน **Vercel** |
| **On-Device Browser AI** | `onnxruntime-web` (WASM Multi-threaded), Web Worker, OffscreenCanvas, Cache API | `public/segmenter.worker.js` + `public/lib/segment.js` (COOP/COEP headers ใน `vercel.json`) |
| **Backend / Cloud Inference** | Python 3.12, FastAPI, Uvicorn, ONNXRuntime (CPU), Pillow, NumPy, Pydantic | `backend/` (`app.py`, `inference.py`, `nutrition.py`, `taxonomy.py`, `ratelimit.py`) + `Dockerfile` |
| **Hardware Wearable** | ESP32-S3-CAM (OV2640/OV5640, OPI PSRAM), Arduino (`WiFiClientSecure`) | Thin Capture Node ส่ง JPEG ผ่าน Wi-Fi 2.4GHz เข้า `POST /api/analyze-image` |
| **Model Training & Data** | PyTorch 2.6 (CUDA 12.4), Hugging Face Transformers, SAM 2.1, OpenCV, PyArrow, ONNX | `training/` (`build_v7_dataset.py`, `train_segformer_v7.py`, `export_onnx.py`, `evaluate.py`, `sam_label.py`) |
| **Mobile App *(พักชั่วคราว)*** | React Native / Expo SDK 58 (`expo-glass-effect`) | `mobile/` |
| **Automated Tests** | Pytest + Node.js Parity Check | `tests/` (`test_nutrition.py`, `test_plate_js.py`, `test_api.py`) |

---

## 6. Workflow Flowcharts

### 6.1 On-Device Web PWA Flow (รูปไม่ออกจากเครื่อง)

```mermaid
flowchart TD
    A["ผู้ใช้เลือก/ถ่ายภาพอาหารบนเว็บ"] --> B["ย่อภาพอ้างอิงที่ 1280px (lib/segment.js)"]
    B --> C["ส่ง ImageBitmap เข้า Web Worker (segmenter.worker.js)"]
    C --> D["Preprocess: ย่อด้านยาว 512px + ImageNet Norm + Edge Pad"]
    D --> E["รัน SegFormer-B2 v7_fp16 บน onnxruntime-web (WASM)"]
    E --> F{"Food Gate: foodProb >= 0.5 และ foodCoverage >= 2%?"}
    F -- "ไม่ใช่" --> G["แจ้งเตือน: ไม่ใช่อาหาร / ภาพไม่ชัด"]
    F -- "ใช่" --> H["Crop & Argmax + ตัด Speck < 0.3%"]
    H --> I["คำนวณสัดส่วนและคะแนน 2:1:1 (lib/plate.js)"]
    H --> J["สร้าง Overlay PNG 4x Bilinear"]
    I --> K["แสดงผลบนหน้าเว็บ + บันทึกลง IndexedDB (lib/store.js)"]
    J --> K
```

### 6.2 Wearable Hardware (ESP32-S3-CAM) → Cloud → Web Real-Time Flow *(Phase 1)*

```mermaid
flowchart LR
    A["ESP32-S3-CAM: กดปุ่มถ่ายภาพ (VGA/SVGA JPEG ~40KB)"] --> B["HTTPS POST /api/analyze-image?compact=1 (ผ่าน Hotspot 2.4GHz)"]
    B --> C["Cloud FastAPI Server (uvicorn --workers 1, Railway Always-On)"]
    C --> D1["Thread A: SegFormer-B2 v7 บน ONNXRuntime CPU (~0.6s)"]
    C --> D2["Thread B: Parallel Decision Model (OOD Guard + Main/Snack, timeout 1.2s)"]
    D1 --> E["รวมผล + คำนวณ 2:1:1 / Weight + Overlay PNG"]
    D2 -- "ทัน <= 1.2s" --> E
    D2 -- "Timeout / Offline -> Fallback" --> E
    E --> F["ตอบ JSON สั้นกลับ ESP32-S3 -> สั่งไฟ LED เขียว/เหลือง/แดง"]
    E --> G["Push ผลเข้า SSE (/api/device/stream + ping ทุก 15s + RAM Cache 60s)"]
    G --> H["Web App โหมด Live (public/app.js) เด้งผลขึ้นจอ + บันทึกใน IndexedDB"]
```

### 6.3 สถาปัตยกรรม Layers ภายในโมเดล SegFormer-B2 Dual-Head

```mermaid
flowchart TD
    IN["Input RGB (1 x 3 x 512 x 512)"] --> S1["MiT-B2 Stage 1 (stride 4, 64 ch, 128x128)"]
    S1 --> S2["MiT-B2 Stage 2 (stride 8, 128 ch, 64x64)"]
    S2 --> S3["MiT-B2 Stage 3 (stride 16, 320 ch, 32x32)"]
    S3 --> S4["MiT-B2 Stage 4 (stride 32, 512 ch, 16x16)"]
    S1 --> MLP["All-MLP Decode Head (Project 768-d + Upsample + Fuse)"]
    S2 --> MLP
    S3 --> MLP
    S4 --> MLP
    MLP --> SEG["seg_logits (1 x 11 x 128 x 128): 11 Food Classes"]
    S4 --> POOL["Global AvgPool + MaxPool (1024-d)"]
    POOL --> GATE["Food Gate Head (Linear 256 + LayerNorm + SiLU + Dropout + Linear 1)"]
    GATE --> FL["food_logit (1 x 1): Food vs Non-Food"]
```

---

## 7. ระบบและการทำงานบนเว็บแอปพลิเคชัน (`public/`)

1. **Single-Page App แบบ Hash Routing (`public/app.js`):**
   - **หน้า `วันนี้` (`#/`):** แสดงคำทักทายตามช่วงเวลา, การ์ดสรุปมื้อที่บันทึกวันนี้, กราฟวงแหวนคะแนน, กราฟจานสัดส่วนจริงเทียบขีดเป้า, และ Sample Gallery (8 เมนูตัวอย่างที่กดลองวิเคราะห์ได้ทันทีโดยไม่ต้องอัปโหลดรูป)
   - **ปุ่ม `ถ่ายมื้อนี้`:** เปิดกล้องหรือคลังภาพบนมือถือและคอมพิวเตอร์ แล้วย่อขนาดภาพก่อนส่งเข้า Web Worker
   - **หน้าผลของมื้อ (`#/meal/<id>`):** แสดงภาพอาหารซ้อนทับหน้ากากสี 5 หมู่ (กดสลับดูเทียบภาพจริงได้), เปอร์เซ็นต์พื้นที่ของผัก/ข้าว-แป้ง/โปรตีน/ผลไม้, คะแนนความสมดุล, และคำแนะนำเฉพาะมื้อ
   - **หน้า `ประวัติ` (`#/history`):** รวมรายการมื้อย้อนหลังแยกตามวัน เก็บถาวรใน IndexedDB บนเบราว์เซอร์ของผู้ใช้ (`public/lib/store.js`)
2. **Offline-First PWA (`public/sw.js` & `public/manifest.webmanifest`):**
   - โหลดไฟล์โมเดล `55.7 MB` ครั้งแรกแล้วแคชไว้ใน Cache API (`food5-models`) ส่วน Shell และ CDN runtime แคชแยกไว้ ทำให้เปิดวิเคราะห์อาหารต่อได้แม้ไม่มีอินเทอร์เน็ต
3. **ฟีเจอร์เพิ่มเติมที่กำลังจะเพิ่มใน Phase 2 (ก่อน Pitch 17 ธ.ค.):**
   - ตัวเลือกสลับ **3 Plate Profiles** (`2:1:1`, `1.5:1.5:1`, `1:2:1`)
   - การ์ด **Daily Cumulative Balance** + คำแนะนำมื้อถัดไป
   - ปุ่ม **Caregiver Summary** คัดลอกสรุปทั้งวันส่งผู้ดูแล/แพทย์ และโหมด **Live Wearable Stream** รับภาพจาก ESP32-S3-CAM
