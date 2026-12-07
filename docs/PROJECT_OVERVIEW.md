# KinWhy AI — ภาพรวมโปรเจกต์ (Project Overview & Technical Architecture)

> **KinWhy AI** — ระบบวิเคราะห์โครงสร้างมื้ออาหารจากภาพถ่ายด้วย Computer Vision ที่ออกแบบมาเพื่อแก้ปัญหาการคุมอาหารในชีวิตประจำวันของคนไทย โดยเน้นความซื่อสัตย์ทางวิทยาศาสตร์ (**Honest Precision**) มากกว่าการเดาตัวเลขแคลอรีและกรัมแบบคลุมเครือ

---

## 1. โปรเจกต์นี้คืออะไร และมีไว้ทำไม

**KinWhy AI** คือระบบติดตามสมดุลโภชนาการแบบ **Two-Sided Caregiver Loop** ที่ผสาน **กล้องห้อยคอ `ESP32-S3-CAM`** เข้ากับ **แอป Native iOS (`ios/KinWhyAI` — SwiftUI OLED Dark Liquid Glass)** เพื่อถ่ายภาพอาหาร 1 มื้อ แล้วจำแนกองค์ประกอบทุกพิกเซลในจานออกเป็น **หมู่อาหารหลัก** เทียบกับสัดส่วนจานมาตรฐานสากลและกรมอนามัย (เช่น **จานสุขภาพ 2:1:1** — ผัก 2 ส่วน : ข้าว-แป้ง 1 ส่วน : โปรตีน 1 ส่วน)

### ปัญหาที่ต้องการแก้ไข
1. **วิกฤตโรค NCDs ในไทย:** เบาหวาน ความดันโลหิตสูง และไขมันในเลือดสูงส่วนใหญ่ไม่ได้เกิดจากการขาดโปรตีน 5 กรัม แต่เกิดจาก **โครงสร้างมื้ออาหารเพี้ยนหนัก** (ข้าว-แป้งล้นจาน ผักน้อยเกินไป)
2. **Calorie-Counting Burnout & Mobile Friction:** แอปนับแคลอรีทั่วไปบังคับให้ค้นหาเมนู ชั่งน้ำหนัก หรือปลดล็อกมือถือเปิดแอปทุกมื้อ ทำให้ผู้ใช้กว่า 80% เลิกใช้ภายใน 1–2 สัปดาห์ โดยเฉพาะ **ผู้สูงอายุ/ผู้ป่วย NCDs** ที่ไม่ถนัดใช้งานเมนูซับซ้อนบนสมาร์ทโฟน
3. **False Precision (ความแม่นยำจอมปลอม):** การถ่ายภาพ 2 มิติภาพเดียวแล้วเคลมว่า *"จานนี้มีโปรตีน 27.4 กรัม, 512 kcal"* ขัดกับหลักฟิสิกส์ เพราะกล้องไม่สามารถมองทะลุความหนาแน่นเนื้อสัตว์ ปริมาณน้ำมันที่ผัด หรือน้ำตาลในซอสได้ แอปนับแคล AI ทั่วไปจึงมีความคลาดเคลื่อนถึง 20–40%

### ปรัชญาหลัก: *Honest Precision ชนะ False Precision*
- **วัดเฉพาะสิ่งที่กล้องมองเห็นได้จริง (Visible Plate-Area Ratio):** ระบายสีพิกเซลให้ผู้ใช้เห็นหลักฐานชัดเจนว่าตรงไหนคือผัก ข้าว-แป้ง หรือโปรตีน
- **ลดภาระทางความคิด (Zero Cognitive Load):** ไม่ต้องชั่ง ไม่ต้องจำตัวเลขแคลอรี แค่ดูสมดุลสายตาจาก Activity Rings และ "งบดุลสะสมรายวัน"

---

## 2. Target Audience & Product Positioning *(Wearable for Parents · App for Family)*

| กลุ่มเป้าหมาย | บทบาทในระบบ | Pain Point & Value Proposition |
|---|---|---|
| **Primary End-User (ผู้สวมใส่กล้อง):** ผู้สูงอายุ, ผู้ป่วย/กลุ่มเสี่ยง NCDs ระยะเริ่มต้น | **สวมกล้องห้อยคอ `ESP32-S3-CAM`** *(แทบไม่ต้องจับแอปบนมือถือเอง)* | แพทย์และนักโภชนาการสอนด้วยสูตร **จาน 2:1:1** อยู่แล้ว แต่ผู้สูงอายุกดบันทึกแอปไม่เป็น กล้องห้อยคอกดปุ่มเดียวจบ (*Zero-Friction*) |
| **Primary Buyer & Viewer (คนเปิดแอป/จ่ายเงิน):** **ลูกหลานผู้ดูแล (Caregivers)**, แพทย์ และนักโภชนาการ | **ใช้แอป Native iOS (`ios/KinWhyAI`)** ติดตามผลข้ามเครื่องผ่านรหัสครอบครัว | อยากรู้ว่าพ่อแม่ที่บ้านกินผักพอหรือแป้งเกินหรือไม่ จึงช่วยผูกมือถือพ่อแม่กับกล้องไว้ครั้งเดียว แล้วเปิดดูรูปอาหารจริงและกราฟ 2:1:1 จากบัญชีของตัวเองได้ทุกที่ |
| **Secondary Target (Software-Only):** วัยทำงานและสายออกกำลังกาย | ใช้แอป iOS ถ่ายจากมือถือได้ทันที (ไม่ต้องซื้อกล้อง) | เบื่อการนับแคลอรี เลือกสลับโปรไฟล์ `1.5:1.5:1` / `1:2:1` ได้ในแอปเดียว |

### ทำไมต้องแยกบทบาท: กล้องสำหรับผู้สูงอายุ ↔ แอปพรีเมียมสำหรับลูกหลาน?
- **Hardware (`ESP32-S3-CAM`) เกิดมาเพื่อลดแรงเสียดทานของผู้สูงอายุ:** ตัวกล้องเป็น **Thin Capture Node** ใช้ **OPI PSRAM** (ช่วง Pitch ไม่ต้องใช้ SD Card) กดปุ่มเดียวแล้วส่งภาพ VGA JPEG (~30–55 KB) ผ่าน **Bluetooth LE 5.0 (BLE GATT Chunking)** เข้ามือถือที่ตั้งค่าไว้ล่วงหน้าใน **~1–2 วินาที** จึงเบา ห้อยคอได้ทั้งวัน โดยไม่ต้องฝังชิป AI ราคาแพงหรือตั้งค่า Wi-Fi บ้าน
- **Multi-Account 1:1 + Caregiver Link (1 บัญชีต่อ 1 คน):** มือถือเครื่องที่เชื่อมกล้องพ่อแม่ใช้บัญชีของพ่อแม่เป็น Gateway ซิงก์ขึ้น Supabase อัตโนมัติ ส่วนลูกหลานหรือหมอใช้บัญชีส่วนตัวเชื่อมผ่าน **รหัสเชิญ 6 หลัก** ทำให้ลูก 1 คนดูแลพ่อแม่ได้หลายคนพร้อมกัน และมื้ออาหารส่วนตัวของลูกไม่ปนกัน
- **UI แอป iOS ออกแบบเพื่อผู้ติดตาม (OLED Dark Liquid Glass):** เมื่อคนเปิดแอปดูทุกวันคือลูกหลานวัยทำงานและแพทย์ การใช้ดีไซน์สไตล์ Apple Health / Fitness จึงสวยงาม ลื่นไหล และสอดคล้องกับการใช้งานจริง

### จุดต่างจากแอปนับแคล AI ทั่วไป
1. **Hybrid AI + Ultra-Low Unit Economics:** ตัววิเคราะห์สัดส่วน (`SegFormer-B2 v7_fp16`, `55.7 MB`) รันได้ทั้งบน Cloud Server (ไม่คิด token รายรูป) และบน **iPhone ตรงๆ เมื่อออฟไลน์** ผ่าน **`LocalONNXAnalyzer` (`0 บาท/รูป`)** ส่วนโหมดออนไลน์เสริมด้วย **Lightweight Decision Layer (`Jev` / Flash-Lite)** ส่งภาพย่อตอบสั้นเพื่อคัดกรองภาพที่ไม่ใช่อาหารและแยกมื้อหลัก/ของว่าง โดยมีต้นทุนต่อรูปต่ำมากเทียบกับ VLM ใหญ่
2. **Privacy by Design (Private Account Storage):** รูปอาหารย่อขนาด (`~80–120 KB`) เก็บใน **Supabase Private Bucket (`meal-photos`) ที่ล็อกสิทธิ์ด้วย Row-Level Security + Signed URLs** เข้าดูได้เฉพาะเจ้าของบัญชีและผู้ดูแลที่เชื่อมรหัส 6 หลักไว้ (เพื่อย้อนดูรูปบนปฏิทินข้ามเครื่องและลบทิ้งได้ทุกเมื่อ) ส่วนโหมด Guest/Offline ประมวลผลและเก็บในเครื่อง iPhone 100%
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

### 3.2 เป้าหมายสัดส่วนจาน 3 โปรไฟล์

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
- **Weighted Daily Cumulative Balance (งบดุลสะสมรายวันแบบถ่วงน้ำหนัก):** เปลี่ยนจากการตัดสินแค่ "มื้อเดียว" เป็นการสะสมทั้งวันโดยถ่วงน้ำหนักขนาดมื้อ (**มื้อหลัก = 1.0**, **มื้อเล็ก/ของว่าง = 0.35**) เพื่อป้องกันไม่ให้ของว่างชิ้นเล็ก (เช่น ไข่ต้ม 1 ฟอง = โปรตีน 100%) ไปดึงสัดส่วนทั้งวันเท่ากับข้าวมื้อใหญ่ พร้อมปุ่มเลือก 1 แตะบนแอปและระบบแยกอัตโนมัติในโหมด Cloud

---

## 4. สถาปัตยกรรมโมเดล AI, Layers และ Algorithm

ระบบ AI แบ่งการทำงานเป็น 2 โหมดที่สลับอัตโนมัติ (Main Online + Offline Fallback):
- **โหมด Online หลัก (`Main Mode` — มีอินเทอร์เน็ต):**
  1. รับภาพจากกล้อง iPhone หรือจากกล้องห้อยคอ **ESP32-S3-CAM** ผ่าน **BLE 5.0 GATT Chunking + CRC32 (`kinwhy_cam_ble.ino` → CoreBluetooth `BLECameraManager.swift`)** *(พร้อมคง `kinwhy_cam.ino` Wi-Fi เป็น Backup)*
  2. ยิง **Vision Decision Layer (`Jev` `jev-latest` TypeSafe System One / Gemini Flash-Lite, `backend/decision.py`, `timeout=1.2s`)** ขนานกับ **`SegFormer-B2 v7_fp16`** (`backend/app.py`):
     - **OOD Food Guard (`Early-Return`):** เช็กผล `Jev` ก่อน — หาก `is_food=False` (โต๊ะไม้, จานเปล่า, มือคน) รีบคืนผลไม่ใช่อาหารทันทีโดยไม่เสียเวลาสร้าง overlay ของ SegFormer
     - **Main Meal vs Snack Classification:** แยกบริบทว่าเป็นมื้อหลัก (`weight 1.0`) หรือของว่าง/เครื่องดื่ม (`weight 0.35`)
  3. **SegFormer-B2 `v7_fp16` (`ONNXRuntime`):** แยกพิกเซลเป็น 11 คลาสอาหาร แล้วคำนวณคะแนนโปรไฟล์ + งบดุลสะสม (Latency รวม ≈ $\max(T_{\text{SegFormer}}, \min(T_{\text{Decision}}, 1.2\text{s}))$)
  4. **บันทึกผลลงบัญชีผู้ใช้ (Supabase Postgres + Private Storage):** เก็บสัดส่วน คะแนน น้ำหนักมื้อ และรูปย่อที่ล็อก RLS (`meal-photos` + Signed URLs) เพื่อเปิดดูข้ามเครื่องบน **History Tab / ปฏิทิน** และอัปเดตให้บัญชี **Caregiver (รหัส 6 หลัก)** ดูได้ทันที
- **โหมด On-Device Offline (`Fallback Mode` — ไม่มีเน็ต / Cloud API ไม่พร้อม):**
  ตัด Decision Layer ออก แล้วรัน `SegFormer-B2 v7_fp16` (`55.7 MB`) บนเครื่อง iPhone 100% ผ่าน **`LocalONNXAnalyzer.swift` + `ORTBridge.m` (ต้นทุน 0 บาท/รูป)** ใช้ Food Gate ของ SegFormer + ปุ่มสลับ `มื้อหลัก / ของว่าง` ในเครื่อง เก็บลง `LocalMealStore` แล้ว **ซิงก์ขึ้น Supabase อัตโนมัติ** (`NWPathMonitor`) ทันทีเมื่อกลับมามีอินเทอร์เน็ต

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
ขั้นตอนใน [LocalONNXAnalyzer.swift](../ios/KinWhyAI/Services/LocalONNXAnalyzer.swift) และ [backend/inference.py](../backend/inference.py) *(รวมถึง Reference Worker ใน [public/segmenter.worker.js](../public/segmenter.worker.js))* ตรงกัน 100%:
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
| **Primary Mobile App (iOS)** | Swift 5 / SwiftUI (OLED Dark Liquid Glass), CoreBluetooth, `ASWebAuthenticationSession`, Keychain, `NWPathMonitor` | `ios/KinWhyAI/` (`BLECameraManager.swift`, `AppStore.swift`, `SupabaseService.swift`, `NutritionEngine.swift`) |
| **On-Device iOS AI Fallback** | `ONNXRuntime` iOS (`ORTBridge.h/.m` Objective-C++ Bridge) + `segformer_v7_fp16.onnx` (`55.7 MB`) | `ios/KinWhyAI/Services/LocalONNXAnalyzer.swift` — รันในเครื่อง 0 บาท/รูป + Auto-sync queue |
| **Backend / Cloud Inference** | Python 3.12, FastAPI, Uvicorn (`--workers 1`), ONNXRuntime (CPU), TypeSafe `Jev` (`jev-latest`) / Flash-Lite | `backend/` (`app.py`, `inference.py`, `nutrition.py`, `decision.py`) + `Dockerfile` + `railway.toml` |
| **Database & Private Storage** | Supabase Auth (Google + Email), Postgres RLS (`profiles`, `meals`, `caregiver_links`), Private Storage (`meal-photos`) | Signed URLs + RLS (1 บัญชีต่อ 1 คน + รหัสครอบครัว 6 หลัก) |
| **Hardware Wearable** | ESP32-S3-CAM (OV2640/OV5640, OPI PSRAM — *ไม่ต้องใช้ SD Card ช่วง Pitch*), NimBLE-Arduino (BLE 5.0 LE) | หลัก: `hardware/esp32_s3_cam/kinwhy_cam_ble.ino` (BLE Chunking + CRC32); Backup: `kinwhy_cam.ino` (Wi-Fi) |
| **Model Training & Data** | PyTorch 2.6 (CUDA 12.4), Hugging Face Transformers, SAM 2.1, OpenCV, PyArrow, ONNX | `training/` (`build_v7_dataset.py`, `train_segformer_v7.py`, `export_onnx.py`, `evaluate.py`, `sam_label.py`) |
| **Archived / Web Reference** | Next.js 15 (`web/`), Vanilla PWA (`public/`), Expo Prototype (`mobile/`) | เก็บเป็นโค้ดอ้างอิง/Archive *(โฟกัสพัฒนา & เดโม Pitch บน Native SwiftUI iOS)* |
| **Automated Tests** | Pytest + Node.js Parity Check | `tests/` (`test_nutrition.py`, `test_plate_js.py`, `test_api.py`) |

---

## 6. Workflow Flowcharts

### 6.1 On-Device iOS Offline Fallback Flow (`LocalONNXAnalyzer.swift`)

```mermaid
flowchart TD
    A["รับภาพจาก iPhone Camera / Photos / BLE"] --> B["ย่อภาพอ้างอิงที่ 1280px (CloudAnalyzerService.resizeJPEG)"]
    B --> C{"มีอินเทอร์เน็ตและ Cloud API พร้อมหรือไม่?"}
    C -- "ไม่มี / Timeout" --> D["Preprocess บน CoreGraphics: ย่อด้านยาว 512px + ImageNet Norm + Edge Pad"]
    D --> E["รัน SegFormer-B2 v7_fp16 บน iOS ONNXRuntime (ORTBridge.m)"]
    E --> F{"Food Gate: foodProb >= 0.5 และ foodCoverage >= 2%?"}
    F -- "ไม่ใช่" --> G["แจ้งเตือน: ไม่พบอาหารในภาพนี้"]
    F -- "ใช่" --> H["Crop & Argmax + ตัด Speck < 0.3% + Overlay PNG"]
    H --> I["คำนวณสัดส่วนและคะแนน 3 โปรไฟล์ (NutritionEngine.swift)"]
    I --> J["บันทึกลง LocalMealStore บนเครื่อง (0 บาท/รูป)"]
    J -. "NWPathMonitor ตรวจพบเน็ตกลับมา" .-> K["Auto-Sync ขึ้น Supabase + Private Storage (meal-photos)"]
```

### 6.2 Wearable Hardware (`ESP32-S3-CAM`) → Native iOS → Caregiver Loop

```mermaid
flowchart TD
    A["ผู้สูงอายุ: กดปุ่มถ่ายบนกล้องห้อยคอ ESP32-S3-CAM<br/>(VGA 640x480 JPEG ~30-55 KB ใน OPI PSRAM · ไม่ต้องใช้ SD Card)"] --> B["ส่งเข้า iPhone ที่ผูกไว้ผ่าน BLE 5.0 GATT Chunking<br/>(2B seq BE + 10B 0xFFFF EOF + IEEE 802.3 CRC32)"]
    B --> C["BLECameraManager.swift: ประกอบ JPEG + ตรวจ Length & CRC32"]
    C --> D{"มือถือออนไลน์อยู่หรือไม่?"}
    D -- "Online (Main Mode)" --> E1["TypeSafe Jev (timeout 1.2s): ใช่ภาพอาหารไหม + มื้อหลัก/ของว่าง?"]
    D -- "Online (Main Mode)" --> E2["SegFormer-B2 v7_fp16 (รันขนาน): แยกพิกเซล 11 คลาสอาหาร"]
    E1 -- "is_food = false" --> E3["Early-Return: คัดภาพขยะออกทันที"]
    E1 -- "is_food = true" --> F["รวมผล (OOD Guard + Meal Weight 1.0/0.35 + สัดส่วนจาน)"]
    E2 --> F
    D -- "Offline (Fallback)" --> G["LocalONNXAnalyzer: รัน SegFormer v7 ในเครื่อง 100% (0 บาท/รูป)"]
    F --> H["บันทึกเข้าบัญชีผู้สวมใส่บน Supabase (meal-photos RLS + Signed URLs)"]
    G -. "Auto-Sync เมื่อมีเน็ต" .-> H
    H --> I["ลูกหลาน / แพทย์ (บัญชีส่วนตัว) เชื่อมรหัส 6 หลัก<br/>เปิดดูรูปและสมดุล 2:1:1 ข้ามเครื่องบนแอป iOS ได้ทันที"]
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

## 7. ระบบและการทำงานบนแอป Native SwiftUI iOS (`ios/KinWhyAI`)

> *(หมายเหตุ: เว็บแอป `web/` และ `public/` ถูกพักเป็น Archive/Reference เพื่อโฟกัสแอป Native SwiftUI iOS และกล้อง BLE เป็นผลิตภัณฑ์หลักสำหรับ Pitch 17 ธ.ค.)*

1. **แท็บ `วันนี้` (`TodayView.swift`):** แถบ Story มื้ออาหารวันนี้ + Full-screen Story Viewer, วงแหวน **Activity Rings (`2:1:1`, `1.5:1.5:1`, `1:2:1`)**, คำแนะนำมื้อถัดไป, การ์ด Bento สถิติ 7 วัน, แถบสถานะ **BLE Live**, และปุ่มแชร์สรุปส่ง **LINE Caregiver**
2. **หน้าผลของมื้อ (`MealDetailView.swift`):** ภาพอาหารซ้อนทับ Color Overlay (สลับเปิด/ปิดได้), ชาร์ตสัดส่วนจาน, ปุ่มสลับ **มื้อหลัก (1.0×) / ของว่าง (0.35×)**, คำแนะนำ และรายการองค์ประกอบที่พบ
3. **แท็บ `ประวัติ` (`HistoryView.swift`):** สรุป KPI รายเดือน, แถบ 7 วันแบบโต้ตอบได้, ปฏิทินเลือกดูมื้อและรูปอาหารย้อนหลังข้ามเครื่อง
4. **แท็บ `กล้อง BLE` (`DeviceView.swift`):** แอนิเมชันสแกนหา `KinWhy-Cam-XXXX`, เชื่อมต่อ **CoreBluetooth**, แสดงความคืบหน้า (`KB`), และปุ่มสั่งถ่ายจากแอป (`CAP`)
5. **แท็บ `โปรไฟล์` & ตั้งค่า (`SettingsView.swift`, `AuthSheetView.swift`):** ตารางภาพมื้ออาหารพร้อมฟิลเตอร์, เลือกโปรไฟล์ 3 สูตร, **ระบบ 1 บัญชีต่อ 1 คน + รหัสเชิญครอบครัว 6 หลัก (`CaregiverSettingsView`)**, และการเข้าสู่ระบบ Google (`ASWebAuthenticationSession`) / Email-Password
6. **แผนรุ่น Production หลัง Pitch:** ดูรายละเอียด microSD Store-and-Forward Queue และ Background BLE Sync ได้ที่ [WEARABLE_BLE_ARCHITECTURE.md](WEARABLE_BLE_ARCHITECTURE.md)
