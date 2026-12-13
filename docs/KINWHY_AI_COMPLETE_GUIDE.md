# KinWhy AI — เอกสารอธิบายโปรเจกต์ฉบับสมบูรณ์ (Complete System & Technical Guide)

> **KinWhy AI** คือแพลตฟอร์มวิเคราะห์สมดุลโภชนาการจากภาพถ่ายจานอาหารแบบ **Two-Sided Caregiver Loop** ที่ผสาน **Computer Vision (SegFormer-B2 v8)** + **Vision Decision Layer** + **กล้องห้อยคอ ESP32-S3 Bluetooth LE** เข้ากับแอป **Web PWA**, **Android Native (Capacitor + ONNX Runtime)** และ **iOS Native (SwiftUI + CoreML/ONNX)** โดยยึดปรัชญา **Honest Precision** — วัดเฉพาะสัดส่วนพื้นที่อาหารที่กล้องมองเห็นได้จริงเทียบสูตรมาตรฐานสากลอย่าง **จานสุขภาพ 2:1:1** โดยไม่หลอกเดาแคลอรีหรือน้ำหนักกรัมจากภาพ 2 มิติ

---

## สารบัญ

1. [บทนำ & ภาพรวมผลิตภัณฑ์ (Executive Summary)](#1-บทนำ--ภาพรวมผลิตภัณฑ์-executive-summary)
2. [ปัญหาที่แก้ & ปรัชญา "Honest Precision"](#2-ปัญหาที่แก้--ปรัชญา-honest-precision)
3. [หลักโภชนาการ, การแมป 5 หมู่, สูตรคะแนน & Daily Balance](#3-หลักโภชนาการ-การแมป-5-หมู่-สูตรคะแนน--daily-balance)
4. [สถาปัตยกรรม Hybrid AI (Online Parallel + On-Device Offline 0 บาท)](#4-สถาปัตยกรรม-hybrid-ai-online-parallel--on-device-offline-0-บาท)
5. [เจาะลึกโมเดล SegFormer-B2 `v8`, Knowledge Distillation และผล Benchmark](#5-เจาะลึกโมเดล-segformer-b2-v8-knowledge-distillation-และผล-benchmark)
6. [ฮาร์ดแวร์กล้องห้อยคอ (`ESP32-S3-CAM`) & โปรโตคอล BLE v2](#6-ฮาร์ดแวร์กล้องห้อยคอ-esp32-s3-cam--โปรโตคอล-ble-v2)
7. [ระบบแอปพลิเคชันทั้ง 3 แพลตฟอร์ม (Web PWA · Android · iOS) & 6 หน้าจอหลัก](#7-ระบบแอปพลิเคชันทั้ง-3-แพลตฟอร์ม-web-pwa--android--ios--6-หน้าจอหลัก)
8. [Cloud Backend API, ฐานข้อมูล Supabase และระบบความปลอดภัย (RLS)](#8-cloud-backend-api-ฐานข้อมูล-supabase-และระบบความปลอดภัย-rls)
9. [โครงสร้าง Repository, การ Build, Deploy และการทดสอบ (Tests)](#9-โครงสร้าง-repository-การ-build-deploy-และการทดสอบ-tests)
10. [ข้อจำกัดของระบบ & แผนพัฒนาต่อ (Limitations & Roadmap)](#10-ข้อจำกัดของระบบ--แผนพัฒนาต่อ-limitations--roadmap)

---

## 1. บทนำ & ภาพรวมผลิตภัณฑ์ (Executive Summary)

| รายการ | รายละเอียดในระบบจริง |
|---|---|
| **ชื่อโปรเจกต์** | **KinWhy AI** (Bundle / Application ID: `ai.kinwhy.app`) |
| **เป้าหมายหลัก** | ติดตามสมดุล **ผัก : ข้าว-แป้ง : โปรตีน** ในชีวิตประจำวันเทียบจานสุขภาพ `2:1:1` (และสูตรนักกีฬา `1.5:1.5:1`, `1:2:1`) พร้อมเชื่อมกล้องห้อยคอและโหมดครอบครัว/ผู้ดูแล |
| **Web PWA (ใช้งานจริง)** | [https://kinwhy-ai.vercel.app](https://kinwhy-ai.vercel.app) — Next.js 15 (`web/`) โฮสต์บน Vercel |
| **Cloud AI API (ใช้งานจริง)** | `https://kinwhy-ai-production.up.railway.app` — Python 3.12 FastAPI (`backend/`) โฮสต์บน Railway |
| **iOS Native App** | Swift 5.9 / SwiftUI (`iOS 17.0+`) ใน [`ios/KinWhyAI/`](../ios/KinWhyAI/) |
| **Android Native App** | Capacitor 7 + Native Kotlin ONNX Plugin ใน [`web/android/`](../web/android/) |
| **Wearable Hardware** | บอร์ดกล้องห้อยคอ `ESP32-S3-CAM` (`NimBLE-Arduino`, BLE Protocol v2) ใน [`hardware/esp32_s3_cam/`](../hardware/esp32_s3_cam/) |
| **โมเดล AI ปัจจุบัน** | `segformer_v8_fp16.onnx` (~53 MB, 10 คลาส, Distill จาก Teacher `SegFormer-B5 640×640`) |
| **ภาษาที่รองรับใน UI** | รองรับ 2 ภาษาเต็มรูปแบบ (**ไทย | English**) ปรับได้ทันทีใน Settings และหน้า Login |

### รูปแบบการใช้งาน: Two-Sided Caregiver Loop (*Wearable for Parents · App for Family*)

| บทบาทผู้ใช้ | ช่องทางหลัก | คุณค่าที่ได้รับ (Value Proposition) |
|---|---|---|
| **ผู้สวมใส่ / ผู้ถูกดูแล** *(ผู้สูงอายุ, ผู้ป่วย/กลุ่มเสี่ยงเบาหวาน & NCDs)* | **กล้องห้อยคอ `ESP32-S3-CAM`** หรือ **มือถือถ่ายปุ่มเดียว** | ไม่ต้องพิมพ์ชื่อเมนู ไม่ต้องชั่งน้ำหนัก แค่กดปุ่มบนกล้องห้อยคอหรือกดปุ่มกล้องกลางจอ ก็บันทึกมื้อได้ทันที |
| **ผู้ดูแล / ครอบครัว / แพทย์** *(Caregivers & Clinicians)* | **Web PWA / iOS / Android** เชื่อมด้วย **รหัสเชิญ 6 หลัก** | ดูภาพถ่ายมื้ออาหารจริงของพ่อแม่ กราฟสมดุล `2:1:1` รายวัน/7 วัน/ปฏิทิน และภาพรวมความเสี่ยงได้จากบัญชีส่วนตัว (1 บัญชีต่อ 1 คน มื้อไม่ปนกัน) |
| **ผู้ดูแลสุขภาพทั่วไป & นักกีฬา** | **Web PWA / iOS / Android** (ไม่ต้องใช้กล้องแยกก็ได้) | สลับโปรไฟล์ได้ทั้ง `2:1:1`, `1.5:1.5:1`, `1:2:1` ดูแนวโน้ม 7 วันและงบดุลสะสมตลอดวันได้ทั้งออนไลน์และออฟไลน์ |

---

## 2. ปัญหาที่แก้ & ปรัชญา "Honest Precision"

### ปัญหาของแอปโภชนาการแบบเดิม
1. **วิกฤต NCDs และพฤติกรรมอาหารเอเชีย/ไทย:** โรคเบาหวาน ความดันโลหิตสูง และไขมันในเลือดสูงส่วนใหญ่สัมพันธ์กับ **สัดส่วนโครงสร้างมื้ออาหารที่เสียสมดุล** (ข้าว-แป้งเกิน ผักน้อย) แต่แอปทั่วไปมักออกแบบจากฐานข้อมูลอาหารตะวันตก
2. **Calorie-Counting Burnout:** การบังคับให้ค้นหาเมนู ใส่ปริมาณเป็นกรัม/ช้อน และชั่งตวงทุกมื้อ ทำให้ผู้ใช้ส่วนใหญ่เลิกใช้ใน 1–2 สัปดาห์ โดยเฉพาะผู้สูงอายุที่ใช้งานสมาร์ทโฟนไม่คล่อง
3. **False Precision (ความแม่นยำจอมปลอม):** การถ่ายภาพ 2 มิติภาพเดียวแล้วอ้างตัวเลข *"512 kcal · โปรตีน 27.4 กรัม"* ขัดกับข้อจำกัดทางฟิสิกส์ เพราะกล้องไม่สามารถมองทะลุความหนาของเนื้อสัตว์ น้ำมันผัด กะทิ หรือน้ำตาลในซอสได้

### แนวทางของ KinWhy AI: *Honest Precision*
- **วัดเฉพาะสิ่งที่มองเห็นได้จริง:** ใช้ Semantic Segmentation แยกรายพิกเซลว่าบนจานมีพื้นที่ **ผัก**, **ข้าว-แป้ง** และ **โปรตีน** กี่เปอร์เซ็นต์ของพื้นที่อาหารหลักทั้งหมด
- **Visual Proof:** แสดงหน้ากากสี (Segmentation Overlay) ทับลงบนรูปอาหารจริง พร้อมเปอร์เซ็นต์แต่ละองค์ประกอบ ให้ผู้ใช้และแพทย์ตรวจสอบย้อนหลังได้ด้วยตาตัวเอง
- **ใช้กรอบที่แพทย์สอนอยู่แล้ว:** อ้างอิงหลัก **2:1:1 Plate Method** ซึ่งเป็นเครื่องมือปรับพฤติกรรมระดับสากลโดยไม่ตั้งเกณฑ์คะแนนใหม่ขึ้นมาเองเกินจริง และระบุข้อจำกัดชัดเจนว่าไม่ได้วินิจฉัยโรคหรือชั่งน้ำหนักกรัม

---

## 3. หลักโภชนาการ, การแมป 5 หมู่, สูตรคะแนน & Daily Balance

ตรรกะโภชนาการทั้งหมดถูกเขียนให้ทำงานตรงกัน **100% (1:1 Parity)** บนทั้ง 4 ส่วนของระบบ ได้แก่:
- Backend (Python): [`backend/nutrition.py`](../backend/nutrition.py), [`backend/taxonomy.py`](../backend/taxonomy.py)
- Web & Android (TypeScript): [`web/src/lib/plate.ts`](../web/src/lib/plate.ts)
- PWA Reference (JavaScript): [`public/lib/plate.js`](../public/lib/plate.js)
- iOS Native (Swift): [`ios/KinWhyAI/Models/NutritionEngine.swift`](../ios/KinWhyAI/Models/NutritionEngine.swift)

### 3.1 การแมปคลาสโมเดล `v8` (10 คลาส) เข้ากับอาหารหลัก 5 หมู่

โมเดล `segformer_v8_fp16.onnx` แบ่งทุกพิกเซลในภาพ (`512×512`) ออกเป็น **10 คลาส** (ดู [`public/models/model.json`](../public/models/model.json)):

| Index | Class ID | ชื่อไทย / English | หมู่โภชนาการ (5 หมู่ กรมอนามัย) | การคำนวณเข้าสัดส่วนจานหลัก |
|---:|---|---|---|---|
| `0` | `background` | พื้นหลัง / จาน / โต๊ะ | — | ไม่นับเข้าพื้นที่อาหาร |
| `1` | `rice` | ข้าว (`Rice`) | หมู่ 2 คาร์โบไฮเดรต | นับเป็น **แป้ง (`carb`)** 100% |
| `2` | `other_starch` | เส้น ขนมปัง มันฝรั่ง (`Noodles, bread, potato`) | หมู่ 2 คาร์โบไฮเดรต | นับเป็น **แป้ง (`carb`)** 100% |
| `3` | `animal_protein` | เนื้อสัตว์ ปลา อาหารทะเล (`Meat, fish, seafood`) | หมู่ 1 โปรตีน | นับเป็น **โปรตีน (`protein`)** 100% |
| `4` | `egg` | ไข่ (`Egg`) | หมู่ 1 โปรตีน | นับเป็น **โปรตีน (`protein`)** 100% |
| `5` | `plant_protein` | เต้าหู้ ถั่ว (`Tofu, beans`) | หมู่ 1 โปรตีน | นับเป็น **โปรตีน (`protein`)** 100% |
| `6` | `vegetable` | ผัก (`Vegetables`) | หมู่ 3 ผัก | นับเป็น **ผัก (`veg`)** 100% |
| `7` | `fruit` | ผลไม้ (`Fruit`) | หมู่ 4 ผลไม้ | รายงานแยกเป็น `fruitPct` *(ไม่นำไปหารสัดส่วนจานหลัก 2:1:1)* |
| `8` | `sweets` | ขนมหวาน (`Desserts / sweets`) | หมู่ 2 คาร์โบไฮเดรต / น้ำตาล | นับเป็น **แป้ง (`carb`)** 100% |
| `9` | `liquid` | น้ำซุป เครื่องดื่ม (`Soup / drinks`) | — | บันทึกเป็น `liquidCoverage` *(ไม่นับเข้าพื้นที่จานอาหาร)* |

> **หมายเหตุ:**
> - **หมู่ 5 ไขมัน:** ไขมันและน้ำมันที่ผัดหรือละลายในแกงมองไม่เห็นเป็นพื้นที่ในภาพ 2 มิติ ระบบจึงไม่แสร้งวัดเป็นเปอร์เซ็นต์พื้นที่ (แต่โค้ชแนะนำในข้อความ)
> - **Backward Compatibility (`mixed_dish`):** โค้ชคำนวณใน `plate.ts`, `nutrition.py`, `NutritionEngine.swift` ยังรองรับคลาส `mixed_dish` จากโมเดลรุ่นก่อน (`v7` ที่มี 11 คลาส) ด้วยสัดส่วนแบ่ง `carb: 0.65`, `protein: 0.25`, `veg: 0.10`

### 3.2 เป้าหมาย 3 โปรไฟล์ (Evidence-Based Plate Profiles)

| Profile ID | รหัสสัดส่วน | เป้าหมาย (`Veg : Carb : Protein`) | กลุ่มเป้าหมาย | แหล่งอ้างอิง |
|---|---|---|---|---|
| `standard` *(default)* | **`2:1:1`** | **50% : 25% : 25%** | คนทั่วไป, ผู้ป่วยเบาหวาน/ก่อนเบาหวาน, ผู้สูงอายุ | กรมอนามัย / สสส., ADA Diabetes Plate 2025, Harvard Healthy Eating Plate, Tufts MyPlate for Older Adults |
| `active` | **`1.5:1.5:1`** | **37.5% : 37.5% : 25%** | ผู้ที่ออกกำลังกายเป็นประจำ | USOPC & UCCS Athlete's Plate® (Moderate) |
| `endurance` | **`1:2:1`** | **25% : 50% : 25%** | นักกีฬา / วันฝึกซ้อมหนัก | USOPC & UCCS Athlete's Plate® (Hard) |

### 3.3 สูตรคำนวณความใกล้เคียงเป้า (`scoreRatio`) และ `Daily Cumulative Balance`

เมื่อรวมพื้นที่เฉพาะ 3 หมู่หลัก (`plateTotal = veg + carb + protein`) แล้วปรับสเกลให้ผลรวมเป็น `100%`:

```text
diff  = |veg - T_veg| + |carb - T_carb| + |protein - T_protein|
score = round(max(0, 100 × (1 - diff / 150)))
```

- **ทำไมตัวหารจึงเป็น `150` พอดีในทุกโปรไฟล์:** เนื่องจากค่าต่ำสุดของเป้าหมายในทุกโปรไฟล์ (`standard`, `active`, `endurance`) คือ `25%` เหมือนกัน ดังนั้นความคลาดเคลื่อน $L_1$ รวมสูงสุดที่เป็นไปได้ (เมื่อ 100% ของจานเทไปอยู่ในกลุ่มที่มีเป้า `25%` กลุ่มเดียว) จึงเท่ากับ $|100 - 25| + |0 - T_2| + |0 - T_3| = 75 + 75 = 150$ พอดี ทำให้คะแนนอยู่ในช่วง `0..100` อย่างสมมาตรทุกโปรไฟล์
- **งบดุลสะสมรายวันแบบถ่วงน้ำหนัก (Weighted Daily Cumulative Balance):**
  - แทนที่จะตัดสินแค่ 1 จาน ระบบสะสมสัดส่วนทุกมื้อที่มีคะแนนในวันนั้นโดยถ่วงน้ำหนักตามประเภทมื้อ:
    - **`main_meal` (มื้อหลัก): น้ำหนัก `1.0×`**
    - **`snack` / `drink` (ของว่าง / เครื่องดื่ม): น้ำหนัก `0.35×`**
  - เพื่อไม่ให้ของว่างชิ้นเล็ก (เช่น ไข่ต้ม 1 ฟองที่เป็นโปรตีน 100%) ไปดึงสมดุลทั้งวันเท่ากับมื้อข้าวหลักทั้งจาน โดยผู้ใช้สลับ `Main meal (1.0×)` ↔ `Snack (0.35×)` เองได้ในหน้า Meal Detail

### 3.4 คำแนะนำและสรุปอัตโนมัติ (Advice & Wearable Overview)
- **ระดับจาน (`advice`):** เปรียบเทียบค่าจริงกับเป้าของโปรไฟล์ที่เลือก เช่น ผัก `< 35%`, แป้ง `> 35%`, โปรตีน `< 15%` หรือ `> 35%` (ปรับ threshold ตามโปรไฟล์ `1.5:1.5:1` / `1:2:1`)
- **ระดับวัน (`nextMealTip`):** คำนวณค่าต่าง `delta = dailyRatio - target` (`±8%` threshold) เพื่อให้คำแนะนำสำหรับ **มื้อถัดไป** แบบ 1 ประโยคชัดเจน
- **Payload สำหรับจอบอร์ด Wearable (`buildWearableOverview` / `wearableOverview`):** รวมผลมื้ออาหารตามช่วงวันเวลาไทย (`Asia/Bangkok`) ออกเป็น `{ veg, carb, protein, dateFrom, dateTo }` สำหรับส่งแสดงสรุปบนจอบอร์ดฮาร์ดแวร์ในขั้นถัดไป

---

## 4. สถาปัตยกรรม Hybrid AI (Online Parallel + On-Device Offline 0 บาท)

KinWhy AI ออกแบบให้ **ทำงานได้เสมอทั้งตอนออนไลน์และออฟไลน์** โดยสลับโหมดให้อัตโนมัติ (หรือผู้ใช้บังคับโหมด `On-Device Only` ได้ใน Settings เพื่อความเป็นส่วนตัวสูงสุดและต้นทุน 0 บาท)

```mermaid
flowchart TD
    SRC["1. ภาพจานอาหาร<br/>(กล้องมือถือ / คลังภาพ / กล้องห้อยคอ ESP32-S3 BLE v2)"] --> MODE{"โหมดวิเคราะห์<br/>(Auto Online / Prefer Local?)"}

    MODE -- "มีเน็ต & Auto Online" --> API["POST /api/analyze-image<br/>(Railway FastAPI Server)"]
    API --> PAR1["Branch A (Async Threadpool)<br/>SegFormer-B2 ONNX<br/>(10 คลาส อาหารไทย + Overlay PNG)"]
    API --> PAR2["Branch B (Parallel, timeout 1.2s)<br/>Vision Decision Layer (backend/decision.py)<br/>(TypeSafe Jev · jev-latest)"]

    PAR2 -- "is_food = false (Early-Return)" --> REJECT["คืนผล: ไม่พบอาหารทันที<br/>(ประหยัดเวลาไม่สร้าง Overlay)"]
    PAR2 -- "is_food = true หรือ Timeout (Fallback)" --> MERGE["รวมผล: สัดส่วนจาน + meal_type/weight (1.0 / 0.35)<br/>+ คำแนะนำ + Overlay PNG"]
    PAR1 --> MERGE

    MODE -- "ออฟไลน์ / Cloud ช้า / โหมดในเครื่อง 100%" --> EDGE{"อุปกรณ์ที่รันอยู่"}
    EDGE -- "iOS App" --> IOS_ORT["LocalONNXAnalyzer.swift + ORTBridge.m<br/>(onnxruntime CoreML/CPU · segformer_v8_fp16)"]
    EDGE -- "Android Capacitor" --> AND_ORT["KinWhyONNXPlugin.kt<br/>(onnxruntime-android NNAPI/CPU · segformer_v8_fp16)"]
    EDGE -- "Web Browser PWA" --> WEB_ORT["public/segmenter.worker.js<br/>(onnxruntime-web Multi-threaded WASM · v8_fp16)"]

    IOS_ORT --> SAVE["คำนวณสัดส่วน 2:1:1 + คะแนน + บันทึกลงเครื่องทันที"]
    AND_ORT --> SAVE
    WEB_ORT --> SAVE
    MERGE --> SAVE

    SAVE --> STORE["Local Storage / IndexedDB / LocalMealStore"]
    STORE -. "เมื่อล็อกอิน & ต่อเน็ต (Auto-Sync Queue)" .-> SUPA["Supabase Postgres + Private Bucket (meal-photos RLS)"]
    SUPA --> CARE["Caregiver / แพทย์ (รหัส 6 หลัก) ดูรูป & ปฏิทินข้ามเครื่องผ่าน Realtime + Signed URLs"]
```

### รายละเอียดการทำงานแบบขนานใน Cloud Backend (`backend/app.py` + `backend/decision.py`)
1. **Image Preprocess:** รับไฟล์สูงสุด `8 MB` (JPEG/PNG), ตรวจ header, ถอดรหัสด้วย `PIL` พร้อมแก้การหมุน `EXIF` (`exif_transpose`) และจำกัดด้านยาว `MAX_SIDE = 2048` (`CloudAnalyzerService` บน iOS ย่อก่อนส่งที่ `1280px` quality `0.85`).
2. **Parallel Execution:** รัน `seg_model.run(im)` ใน Threadpool **พร้อมกัน** กับ `decision.classify_meal(data, timeout=1.2s)` ผ่าน `asyncio.gather` / `create_task`
3. **Vision Decision Layer (`backend/decision.py`):**
   - ย่อภาพเป็น JPEG ความละเอียดเล็ก (`max side = 384px`, `min side = 288px`, `quality = 75`) เพื่อประหยัด bandwidth & latency
   - เชื่อมต่อ **TypeSafe System One (`Jev`)**: ยิง `https://api.typesafe.ai/v1/systemone` ด้วยโมเดล `jev-latest` (`TYPESAFE_API_KEY`) ถามแบบ Type-Safe (`is_food` type `noul` + `meal_type` type `choice`: `main_meal` / `snack` / `drink`)
   - **Early-Return Guard:** ถ้า Decision Layer ตอบกลับทันภายใน `1.2s` ว่า `is_food: false` (เช่น ถ่ายโต๊ะเปล่า จานเปล่า มือคน กำแพง) เซิร์ฟเวอร์จะคืนผล `is_food = false, decision_rejected = true` ทันทีโดยไม่รอสร้าง Overlay PNG ของ SegFormer
   - **Graceful Degradation:** ถ้าไม่ได้ตั้ง `TYPESAFE_API_KEY`, เน็ตช้าเกิน `1.2s`, หรือ API error จะคืน `None` เพื่อให้ผลจาก SegFormer Food Gate ทำงานต่อได้โดยไม่สะดุด

---

## 5. เจาะลึกโมเดล SegFormer-B2 `v8`, Knowledge Distillation และผล Benchmark

### 5.1 สถาปัตยกรรม Dual-Head (`MiT-B2` + `All-MLP Decode` + `Food Gate`)

```text
Input Image (1 × 3 × 512 × 512, RGB ImageNet-Normalized)
  │
  ▼
[Encoder: Mix Vision Transformer (MiT-B2)]
  ├─ Stage 1: Stride  4 → (B,  64, 128, 128)
  ├─ Stage 2: Stride  8 → (B, 128,  64,  64)
  ├─ Stage 3: Stride 16 → (B, 320,  32,  32)
  └─ Stage 4: Stride 32 → (B, 512,  16,  16)
        │                                       │
        ▼ (Multi-Scale Feature Fusion 1–4)      ▼ (Stage 4 Global Pooling)
[Head 1: All-MLP Semantic Decode Head]  [Head 2: Food vs Non-Food Gate Head]
  ├─ Project C_i → 768 + Upsample 4x      ├─ Concat([GlobalAvgPool, GlobalMaxPool]) → (B, 1024)
  ├─ Concat 3072-d → Fuse 768-d           ├─ Linear(1024 → 256) + LayerNorm + SiLU + Dropout(0.2)
  └─ Conv2d 1×1 → seg_logits (B,10,128,128)└─ Linear(256 → 1) → food_logit (B, 1)
```

### 5.2 Inference Pipeline ที่ตรงกันทุกแพลตฟอร์ม (Python / Swift / Kotlin / JS)

1. **Aspect-Preserving Resize:** ย่อ/ขยายให้ด้านยาวเท่ากับ `512 px` (`nw, nh` ≥ 16)
2. **ImageNet Normalization:** `(pixel / 255.0 - mean) / std` (`mean = [0.485, 0.456, 0.406]`, `std = [0.229, 0.224, 0.225]`)
3. **Edge-Replicate Padding:** เติมขอบด้านขวาและด้านล่างแบบลอกขอบ (`edge`) ให้ครบ `512 × 512` เพื่อไม่ให้ภาพอาหารบิดสัดส่วน (และไม่ให้ขอบดำหลอกโมเดล)
4. **ONNX Forward:** ได้ `seg_logits [1, 10, 128, 128]` (output stride = 4) และ `food_logit [1, 1]`
5. **Unpadded Crop & Argmax:** ตัดเอาเฉพาะบริเวณภาพจริง `[:round(nh/4), :round(nw/4)]` แล้วเลือกคลาสที่มี logit สูงสุดต่อพิกเซล
6. **Speck Removal (`SPECK = 0.003`):** คลาสที่มีพื้นที่น้อยกว่า `0.3%` ของพื้นที่ภาพจริงจะถูกปัดเป็น `background` เพื่อกำจัดจุดรบกวน
7. **Food Gate:** ยอมรับว่าเป็นภาพอาหารเมื่อ `sigmoid(food_logit) >= 0.5` **และ** พื้นที่อาหาร (`foodCoverage = 1 - background`) `>= 2%` (`0.02`)
8. **Color Overlay PNG:** ลงสี RGBA ตามกลุ่มสารอาหาร (`Veg` สีเขียว `(16,185,129)` / `(34,160,90)`, `Carb/Sweets` สีเหลืองอำพัน `(217,119,6)` / `(240,165,0)`, `Protein` สีแดงกุหลาบ `(225,29,72)` / `(229,72,77)`, `Fruit` สีม่วง, `Liquid` สีฟ้า) แล้วขยาย `4×` ด้วย Bilinear Interpolation ให้ขอบเนียน

### 5.3 วิวัฒนาการการเทรน `v7 → v8` ด้วย Knowledge Distillation (`B5 → B2`)

- **จาก `v7` (11 คลาส, 18,850 แถว) สู่ `v8` (10 คลาส, `compiled_v8_train.parquet` 20,428 แถว / `4,124` ภาพไทยคลีน):**
  1. **ตัดคลาสกำกวม `mixed_dish` ออก** (`train_segformer_v8.py`) เพื่อลดจาก 11 เหลือ 10 คลาสที่เป็นรูปธรรม (โดยนำ checkpoint `v7` มา slice น้ำหนักหัวจำแนกคลาสผ่าน `V3_KEEP_INDICES_FOR_V8` รักษาความรู้เดิมทั้งหมด)
  2. **จำลองกล้องห้อยคอจริงในการ Augment:** เพิ่มการบีบอัดภาพแบบ VGA JPEG (Quality `12..40`) และ Mild Blur เพื่อให้แม่นยำกับภาพจาก `ESP32-S3-CAM` รวมถึงเพิ่มน้ำหนัก Loss ให้ `rice` และ `egg` ที่เคยสับสนกัน
  3. **เทรน Teacher ระดับใหญ่ (`SegFormer-B5 640×640`) บน Vast.ai:** ใช้ `1x RTX 4090 (24 GB)` เทรน `10 epochs` (`BF16`, ~45–60 นาที) ได้ `segformer_b5_v8_teacher_last_ema.pt` (`training/vast_run_b5.sh`)
  4. **Online Knowledge Distillation ลง `SegFormer-B2` (`training/train_segformer_v8_kd.py`):** ถ่ายทอดความรู้จาก Teacher `B5` ลง Student `B2` บน GPU 8 GB (`BF16`) ด้วยฟังก์ชันสูญเสีย `0.65 × L_hard + 0.35 × L_kd_seg (T=2.0) + 0.10 × L_kd_food`
  5. **FP16 Export (`keep_io_types=True`):** แปลงเป็น `segformer_v8_fp16.onnx` ขนาดเหลือเพียง **`~53 MB`** (จาก `110.8 MB` ของ `fp32`) พร้อมคง input/output เป็น `float32` โดยไม่เสียความแม่นยำเหมือน dynamic INT8

### 5.4 ผล Benchmark ที่วัดจริง (`eval_segformer_v8_fp32.json` เทียบเวอร์ชันก่อนหน้า)

> ค่าทั้งหมดมาจากผลรันจริงใน [`training/eval_segformer_v8_fp32.json`](../training/eval_segformer_v8_fp32.json) (`use_tta: false`, `cpu_ms_median: 601.6 ms`) และ [`training/EXPERIMENT_LOG.md`](../training/EXPERIMENT_LOG.md)

| รุ่นโมเดล | Size | Thai Test (149) mIoU / 2:1:1 MAE *(med)* | Thai Daily (110) 2:1:1 MAE *(med)* | FoodCal (66) 2:1:1 MAE *(med)* | FoodSeg103 (2,135) Group mIoU / Class mIoU | UECFoodPix (1,000) Food IoU | Non-Food Reject (300) | THFOOD-50 Recall (50) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `v5_int8` *(อดีต)* | 54.7 MB | 73.81 / 9.36 *(3.23)* | 10.02 *(3.23)* | 4.65 *(2.67)* | — | — | — | — |
| `v6b_fp32` | 110.8 MB | 74.74 / 9.15 *(3.13)* | 9.83 *(3.17)* | 4.56 *(2.68)* | 71.24* / 60.43 | — | 100.0% | 100.0% |
| `v7_fp16` / `v7_fp32` | 55.7 / 110.8 MB | **75.07** / 8.43 *(2.73)* | 8.98 *(2.63)* | 4.24 *(2.37)* | 77.64 / 61.78 | 83.24 | 100.0% | 100.0% |
| **`v8` (`v8_fp32` eval / `v8_fp16` deployed)** | **~53 MB (`fp16`)** | 74.81 / **7.23 pp** *(2.73)* | **7.88 pp** *(3.00)* | **3.19 pp** *(1.98)* | **77.90** / **64.86** | **87.29** | **100.0%** | **100.0%** |

**พัฒนาการเด่นของ `v8` เทียบอดีต:**
- **Thai Test (`n=149`) 2:1:1 MAE** ลดลงต่อเนื่องจาก `10.66 (v4)` → `9.36 (v5)` → `8.43 (v7)` → **`7.23 pp (v8)`** และ `class_mIoU` พุ่งเป็น **`59.92`** (`rice` 66.68, `animal_protein` 78.74, `vegetable` 71.56, `egg` 61.93, `plant_protein` 31.09, `liquid` 33.27)
- **Thai Daily (`n=110`) 2:1:1 MAE** ลดจาก `10.02 (v5)` → `8.98 (v7)` → **`7.88 pp (v8)`** (`class_mIoU` `53.01`, `vegetable` `74.78`, `egg` `74.38`)
- **FoodCal จานเดียว (`n=66`) 2:1:1 MAE** ลดลงเหลือเพียง **`3.19 pp`** (median **`1.98 pp`**)!
- **FoodSeg103 Validation (`n=2,135`)** ทำสถิติสูงสุด `plate_group_mIoU = 77.90`, `class_mIoU = 64.86`, `2:1:1 MAE = 8.3 pp`
- **UECFoodPix (`n=1,000`)** พุ่งจาก `83.24` → **`87.29`** และยังคงความแม่น **Non-food Reject `100.0%`** / **Food Recall `100.0%`**

---

## 6. ฮาร์ดแวร์กล้องห้อยคอ (`ESP32-S3-CAM`) & โปรโตคอล BLE v2

### 6.1 ทำไมต้อง "Companion-First BLE"?
- **ลดภาระผู้ใช้ (Zero Friction):** ผู้สูงอายุไม่ต้องตั้งค่า Wi-Fi บ้านหรือ Hotspot แค่ผู้ดูแลผูก Bluetooth กับมือถือให้ครั้งเดียว พอกดปุ่มถ่ายบนกล้อง ภาพจะไหลเข้ามือถือผ่าน Bluetooth LE แล้วซิงก์ต่อเอง
- **ประหยัดพลังงานและต้นทุนฮาร์ดแวร์:** ไม่ต้องฝังชิป NPU ในกล้อง ใช้เพียงบอร์ด `ESP32-S3` (ชิปรองรับ BLE 5.0 LE, `NimBLE-Arduino`, `OPI PSRAM`) ถ่ายภาพ VGA `640×480` JPEG (`quality = 12`, ขนาด `~30–55 KB`) กดถ่ายบน Pin `PIN_BTN = 1` แสดงสถานะด้วย `PIN_LED = 21` (พร้อมเฟิร์มแวร์สำรองแบบ Wi-Fi HTTP ใน [`hardware/esp32_s3_cam/kinwhy_cam.ino`](../hardware/esp32_s3_cam/kinwhy_cam.ino))
- รองรับบอร์ด 2 รุ่นใน [`hardware/esp32_s3_cam/kinwhy_cam_ble.ino`](../hardware/esp32_s3_cam/kinwhy_cam_ble.ino): **`BOARD_XIAO_ESP32S3_SENSE`** (default) และ **`BOARD_FREENOVE_ESP32S3_WROOM`**

### 6.2 GATT UUIDs ที่ล็อกตรงกันทั้ง Firmware, Web, Android และ iOS
- **Device Advertised Name:** `KinWhy-Cam-XXXX`
- **`KINWHY_SERVICE_UUID`:** `9a520001-7c3d-4e92-b1a0-8f4d2e6c0001`
- **`PHOTO_CHAR_UUID` (`NOTIFY`):** `9a520002-7c3d-4e92-b1a0-8f4d2e6c0001` — ช่องส่ง Metadata (`0xFFFE`), JPEG Chunks (`0x0000..`) และ EOF (`0xFFFF`)
- **`CTRL_CHAR_UUID` (`WRITE | WRITE_NR | NOTIFY`):** `9a520003-7c3d-4e92-b1a0-8f4d2e6c0001` — ช่องคำสั่ง (`CAP`, `TM:`, `AK:`) และข้อความสถานะ

### 6.3 ลำดับการทำงาน BLE Protocol v2 (Time Sync · Framing · CRC32 · Deduplication ACK)

```text
Mobile App (iOS / Web / Android)                     ESP32-S3-CAM (NimBLE)
       │                                                     │
       ├── 1. Connect GATT & Write "TM:<unix_utc_sec>" ─────▶│ ตั้ง/ซิงก์เวลาบนบอร์ด & ปิดช่วงออฟไลน์
       ├── 2. Enable Notifications on PHOTO_CHAR_UUID ──────▶│
       │                                                     │
       │◀── [Optional/Live: Button press or App writes "CAP"]┤ ถ่าย VGA 640×480 JPEG (OPI PSRAM)
       │                                                     │
       │◀── 3. Meta Packet (15B, seq = 0xFFFE BE) ───────────┤ photoId(4B), timeKind(1B), fromUtc(4B), toUtc(4B)
       │◀── 4. Data Chunks (seq = 0x0000 .. 0xFFFD) ─────────┤ 2B seq BE + ~240B JPEG payload (pacing ~8ms)
       │◀── 5. EOF Marker (10B, seq = 0xFFFF BE) ────────────┤ totalLen(4B) + IEEE 802.3 CRC32(4B, 0xEDB88320)
       │                                                     │
  [Verify Length + SOI(FFD8)/EOI(FFD9) + CRC32 + Save Local] │
       │                                                     │
       ├── 6. Write "AK:<photoId>:<CRC32_HEX8>" on CTRL ────▶│ ตรวจจับคู่ photoId & CRC32 แล้วลบออกจากคิว
```

**การจัดการวันที่เวลาไทย (`Asia/Bangkok`, `UTC+7`) สำหรับรูปที่ถ่ายขณะไม่ได้เชื่อม Bluetooth:**
- **`timeKind = 0` (`EXACT`):** ใช้ `fromUtc` เป็นเวลาถ่ายจริง จัดเข้าวันนั้นตามเวลาไทยทันที
- **`timeKind = 1` (`RANGE`):** มีช่วง `[fromUtc, toUtc]`
  - หากอยู่ในวันไทยเดียวกัน → จัดเข้าวันนั้นอัตโนมัติพร้อมแสดงช่วงเวลาถ่าย
  - หาก **คร่อมวัน** → แอปติดป้าย `ยืนยันวัน` (`Confirm date`) ในหน้า `History` ให้ผู้ใช้เลือกวันที่ถูกต้อง
- **`timeKind = 2` (`UNKNOWN`)** หรือเฟิร์มแวร์ v1 ที่ไม่มี `0xFFFE`: ผูกกับช่วง `{lastBleSeenAt – connectedAt}` และใช้กฎเดียวกัน
- **กันรูปซ้ำด้วย `AK`:** หากบอร์ดส่ง `photoId:CRC32` เดิมซ้ำเพราะรอบก่อนไม่ได้รับ `AK` แอปจะไม่สร้างมื้อใหม่ซ้ำซ้อน แต่ตอบ `AK:<photoId>:<CRC32_HEX8>` กลับทันทีเพื่อให้บอร์ดลบคิวทิ้งได้อย่างปลอดภัย

ดูรายละเอียดโค้ดอ้างอิงเพิ่มเติมใน [`docs/WEARABLE_BLE_ARCHITECTURE.md`](WEARABLE_BLE_ARCHITECTURE.md), [`web/src/lib/ble.ts`](../web/src/lib/ble.ts) และ [`ios/KinWhyAI/Services/BLECameraManager.swift`](../ios/KinWhyAI/Services/BLECameraManager.swift)

---

## 7. ระบบแอปพลิเคชันทั้ง 3 แพลตฟอร์ม (Web PWA · Android · iOS) & 6 หน้าจอหลัก

ทั้ง Web PWA, Android Native (Capacitor) และ iOS Native ออกแบบด้วย **Adaptive Light & OLED Dark Liquid Glass + Crisp Editorial Jewel Palette** ให้หน้าตาและพฤติกรรมตรงกัน **1:1**:

| ด้าน | Web PWA (`web/`) | Android Native (`web/android/`) | iOS Native (`ios/KinWhyAI/`) |
|---|---|---|---|
| **Framework & UI** | Next.js 15 App Router + React 19 + Tailwind CSS v4 | ห่อจาก `web/` ด้วย Capacitor 7 (`webDir: "out"`) | SwiftUI แท้ (`Deployment Target iOS 17.0`) |
| **Offline ONNX AI** | `onnxruntime-web` ใน Web Worker (`segmenter.worker.js`, Multi-thread WASM) | `KinWhyONNXPlugin.kt` (`onnxruntime-android 1.20.1` + **NNAPI EP / CPU**) | `LocalONNXAnalyzer.swift` + `ORTBridge.m` (`onnxruntime.xcframework` + **CoreML / CPU**) |
| **BLE Camera v2** | Web Bluetooth API | `@capacitor-community/bluetooth-le` (Android 12+ `BLUETOOTH_SCAN`/`CONNECT`) | CoreBluetooth (`BLECameraManager.swift`) |
| **Camera / Gallery** | Web `<input type="file" capture>` | `@capacitor/camera` (Android native picker/camera ไร้ปัญหา WebView) | `CameraPicker` + `PhotosPicker` |
| **OAuth & Storage** | Supabase SSR / LocalStorage + IndexedDB (`use-kinwhy-meals.ts`) | `@capacitor/browser` + `@capacitor/app` Deep Link (`kinwhy://auth-callback`) | `ASWebAuthenticationSession` (`kinwhy://auth-callback`) + Keychain + `LocalMealStore` + `NWPathMonitor` |
| **การจัดการ Binary โมเดล** | เสิร์ฟ `web/public/models/segformer_v8_fp16.onnx` | `build-capacitor.mjs` คัดลอกเข้า Android `assets/models/` แล้ว **ตัดออกจาก `out/models/` เพื่อไม่ให้ `.apk` เบิ้ลขนาดโมเดล 53 MB 2 รอบ** | ผูก `../public/models/segformer_v8_fp16.onnx` ใน `project.yml` เป็น bundle resource |

### รายละเอียด 6 หน้าจอหลัก (Bilingual `ไทย | EN` เต็มระบบ)
1. **วันนี้ (`Today` — `/`, `TodayView.swift`):**
   - Header + ปุ่มบัญชีผู้ใช้ + IG-style Story Rail (`ของฉัน / Me`, สมาชิกที่ดูแล, `ติดตาม / Follow`) + Full-screen `MealStoryViewer`
   - แถบ BLE Live Status Pill (ขึ้นอัตโนมัติเมื่อเชื่อมกล้อง + ปุ่มกด `Capture / ถ่ายภาพ`)
   - Hero Card: วงแหวน **Activity Rings** (สีเขียวมรกต=ผัก, อำพัน=แป้ง, กุหลาบ=โปรตีน), คำประเมินสมดุล (`scoreWord`), ตัวเลขเทียบเป้า และ `nextMealTip` (สถานะว่างแสดงปุ่ม `Scan Meal` / `ถ่ายมื้อแรก`)
   - การ์ด **Last 7 Days / ภาพรวม 7 วันล่าสุด**: Grid 2 คอลัมน์ (`2:1:1 Match` 7-day bar chart + `Streak` dot tracker) และการ์ดเต็มความกว้าง `7-Day Balance`
2. **ประวัติ (`History` — `/history`, `HistoryView.swift`):**
   - แถบเลือกวัน 7 วันพร้อมวงแหวนคะแนนรายวัน + ปุ่มขยาย **ปฏิทินรายเดือน (Calendar)**
   - แสดงการ์ดสรุปวันที่เลือก (Activity Rings) + รายการมื้ออาหารเรียงตามเวลา พร้อม mini `PlateSvg`, ป้าย `Snack` (`ของว่าง`), `Synced` (`ซิงก์ออฟไลน์`) และปุ่ม `Confirm date` (`ยืนยันวัน`) สำหรับรูป BLE ที่ถ่ายข้ามวัน
3. **รายละเอียดมื้ออาหาร (`Meal Detail` — `/meal/[id]` & `/meal/view`, `MealDetailView.swift`):**
   - แสดงภาพจานอาหาร + สวิตช์เปิด/ปิด **Color Segmentation Overlay**
   - สวิตช์ปรับน้ำหนักมื้อ **`Main meal (1.0×)` ↔ `Snack (0.35×)`**
   - `ScoreRing` + `ShareBars` (Veg / Carbs / Protein เทียบเป้า) + คำแนะนำรายจาน + สัดส่วนคลาสที่ตรวจพบ (%) + ปุ่มลบมื้อ
4. **การดูแล (`Care` — `/care`, `DeviceView.swift`):**
   - การ์ดสถานะ **กล้องห้อยคอ BLE (Pendant Camera)** พร้อม Modal ค้นหา/เชื่อมต่อ/ตัดเชื่อมต่อ/สั่งถ่ายภาพ
   - เมนู `+`: เลือกติดตามด้วยรหัส 6 หลัก หรือจับคู่กล้อง BLE
   - รายการ **กำลังติดตาม (Following):** กดเข้าดูโปรไฟล์สมาชิก (`PatientProfileModal` / `PatientProfileView`) แบบ Read-Only พร้อมระบบ **ตั้งชื่อเล่นช่วยจำเฉพาะในเครื่อง** (`#ชื่อเล่น`)
   - แถบ **รหัสเชิญของคุณ (Your invite code):** สร้างรหัส 6 หลัก, คัดลอก/แชร์รหัส และจัดการยกเลิกสิทธิ์ผู้ดูแลที่เชื่อมต่ออยู่
5. **โปรไฟล์ & ตั้งค่า (`Profile & Settings` — `/settings`, `SettingsView.swift`):**
   - หน้าโปรไฟล์สไตล์ Instagram: 3 KPI (`Meals`, `Avg`, `Days`), ป้ายโปรไฟล์ (`2:1:1 · General · Diabetes`), 6 Filter Highlights (`All`, `Balanced`, `Veggies`, `Carbs`, `Protein`, `Snacks`)
   - แท็บ 2 มุมมอง: **3-Column Photo Grid** และ **7-Day Overview** (`Today` summary card, `7-Day Insights`, `7-Day Trend`, `7-Day Balance` with `Ideal`/`High`/`Low`/`Extra`, และ `Eating Rhythm`)
   - แผ่นตั้งค่า (`Settings Sheet`) จัดเรียงสะอาดเป็น 3 กลุ่ม: (1) Account card, (2) Preferences card (**Theme** Dark/Light/Auto + **Language** `ไทย | EN` + **Plate Profile** `2:1:1`/`1.5:1.5:1`/`1:2:1` + **On-Device AI toggle**), (3) Links & Data card (เปลี่ยนชื่อแสดงผล, ครอบครัว/ผู้ดูแล, ลบข้อมูลในเครื่อง, ลบบัญชีถาวร)
6. **เข้าสู่ระบบ & สลับบัญชี (`Login & Account Switcher` — `/login`, `AuthSheetView.swift`):**
   - รองรับ Email/Password และ Google OAuth, สลับหลายบัญชีบน iOS, ตั้งชื่อแสดงผลครั้งแรก และมีปุ่มสลับภาษา `EN / ไทย` ที่มุมขวาบน

---

## 8. Cloud Backend API, ฐานข้อมูล Supabase และระบบความปลอดภัย (RLS)

### 8.1 Cloud FastAPI Endpoints ([`backend/app.py`](../backend/app.py))

| Method & Route | หน้าที่ | รายละเอียดสำคัญ |
|---|---|---|
| `GET /api/health` | เช็กความพร้อมเซิร์ฟเวอร์ | คืนค่า `status`, `model` (`v8-fp16`/`v8-fp32`), `version`, `decision_configured`, `access_code_required`, `energy_levels` |
| `POST /api/analyze-image` | Endpoint หลักของแอปและ BLE | รับ Multipart Image (`≤ 8 MB`) + `energy_level` + query `?compact=true` / `?source=device` → รัน `SegFormer` ขนานกับ TypeSafe `Jev` (`timeout=1.2s`), แจ้ง SSE ถ้ามาจาก `device`/`compact` และ **ไม่บันทึกรูปลงดิสก์เซิร์ฟเวอร์** |
| `GET /api/device/latest` | ดึงผลกล้อง BLE ล่าสุด | อ่าน in-memory cache (`TTL = 60 วินาที`, zero-disk) |
| `GET /api/device/stream` | Live Server-Sent Events (SSE) | ส่ง event `meal` แบบเรียลไทม์พร้อม heartbeat `: ping` ทุก `15 วินาที` |

- **Security Headers & Rate Limiting:** ใช้ Shared Access Code (`X-Access-Code` ด้วย `hmac.compare_digest`), Rate limiter ใน [`backend/ratelimit.py`](../backend/ratelimit.py) กันยิงถี่ (`429`), และใส่ `Cross-Origin-Opener-Policy: same-origin` / `Cross-Origin-Embedder-Policy: credentialless` ให้เบราว์เซอร์เปิด Multi-threaded WASM ของ `onnxruntime-web` ได้

### 8.2 Supabase Schema & Row-Level Security ([`web/supabase/schema.sql`](../web/supabase/schema.sql))

- **ตาราง `public.profiles`:** เก็บ `display_name`, `plate_profile` (`standard` | `active` | `endurance`), `role` (`patient` | `caregiver` | `clinician`) พร้อม Trigger `handle_new_user()` สร้างโปรไฟล์ให้อัตโนมัติเมื่อสมัครสมาชิก
- **ตาราง `public.meals`:** เก็บ `user_id`, `created_at`, `meal_type` (`main_meal` | `snack` | `drink`), `meal_weight`, `is_food`, `ratio` JSONB, `score`, `class_areas` JSONB, `advice` JSONB, `photo_path`, `overlay_path`, `source` (`web` | `wearable`), `model_version` — เปิดใช้งาน **Supabase Realtime** บนตารางนี้
- **ตาราง `public.caregiver_links`:** เก็บคู่ `patient_id` ↔ `caregiver_id`, `invite_code`, `status` (`pending` | `active` | `revoked`)
- **Private Storage Bucket `meal-photos` (`public = false`):**
  - ล็อก RLS ให้เข้าถึงได้เฉพาะเจ้าของ (`foldername = auth.uid()`) และผู้ดูแลที่มีสถานะ `active` ใน `caregiver_links` ดึงภาพผ่าน Signed URLs ชั่วคราวเท่านั้น
- **Secure RPCs:**
  - `accept_caregiver_invite(p_code)` (`SECURITY DEFINER`): ผูกผู้ดูแลกับรหัส `pending` (ห้ามผูกกับบัญชีตัวเอง)
  - `delete_my_account()` (`SECURITY DEFINER`): ลบรูปทั้งหมดใน `storage.objects` ของผู้ใช้และลบ `auth.users` (Cascade ลบ `profiles`, `meals`, `caregiver_links` ตามข้อกำหนด App Store Guideline 5.1.1(v))

---

## 9. โครงสร้าง Repository, การ Build, Deploy และการทดสอบ (Tests)

```text
kinwhy-ai/
├── web/                        # Next.js 15 PWA (Vercel) & Capacitor Source
│   ├── src/app/                # App Router pages (/, /history, /care, /settings, /login, /meal/[id], /meal/view, /auth/callback)
│   ├── src/components/         # UI components (AppDock, ActivityRings, ShareBars, NutritionOverview, LanguageProvider ฯลฯ)
│   ├── src/lib/                # plate.ts, ble.ts, segment.ts, native-onnx.ts, i18n.ts, store.ts, use-kinwhy-meals.ts
│   ├── scripts/                # build-capacitor.mjs (static export + asset sync ไร้ไฟล์ onnx ซ้ำซ้อน)
│   ├── android/                # Android Gradle Project + KinWhyONNXPlugin.kt (NNAPI ONNX)
│   └── supabase/               # schema.sql (Tables, RLS, Triggers, RPCs, Private Storage)
├── ios/                        # Native SwiftUI Xcode Project (KinWhyAI.xcodeproj)
│   ├── KinWhyAI/Models/        # NutritionEngine.swift, StoredMeal.swift
│   ├── KinWhyAI/Services/      # AppStore.swift, BLECameraManager.swift, LocalONNXAnalyzer.swift, ORTBridge, SupabaseService.swift
│   ├── KinWhyAI/Theme/         # KinWhyTheme.swift (Liquid Glass + L10n)
│   └── KinWhyAI/Views/         # RootTabView, TodayView, HistoryView, DeviceView, SettingsView, MealDetailView, AuthSheetView
├── backend/                    # FastAPI Server (app.py, decision.py, inference.py, nutrition.py, ratelimit.py, taxonomy.py)
├── hardware/esp32_s3_cam/      # เฟิร์มแวร์กล้อง ESP32-S3 (kinwhy_cam_ble.ino + kinwhy_cam.ino)
├── training/                   # เตรียมข้อมูล (SAM 2.1), Teacher B5-640, KD B2 v8, Evaluate & ONNX Export
├── public/                     # โมเดล ONNX กลาง (segformer_v8_fp16.onnx, model.json) + reference assets
├── docs/                       # เอกสารสเปกเทคนิค, BLE Protocol v2, คู่มือ Capacitor/iOS/Vast.ai
├── tests/                      # pytest: test_api.py, test_nutrition.py, test_plate_js.py
├── Dockerfile & railway.toml   # Config สำหรับ Deploy Backend บน Railway
└── vercel.json & web/vercel.json
```

### คำสั่ง Build / Run / Test สำหรับนักพัฒนา

| งาน | คำสั่ง | หมายเหตุ |
|---|---|---|
| **รัน Web Dev Server** | `cd web && npm install && npm run dev` | เปิดที่ `http://localhost:3000` |
| **Build Web Production (Vercel)** | `npm --prefix web run build` | Build Next.js SSR + PWA + Typecheck + ESLint |
| **Build Android Capacitor + APK** | `cd web && npm run build:cap` แล้ว `cd android && ./gradlew assembleDebug` | ดูรายละเอียด Windows Setup ใน [`WINDOWS_ANDROID_CAPACITOR_HANDOFF.md`](WINDOWS_ANDROID_CAPACITOR_HANDOFF.md) |
| **Build iOS App** | `xcodebuild -project ios/KinWhyAI.xcodeproj -scheme KinWhyAI -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | ต้องตั้งค่า `ios/Secrets.xcconfig` จาก `Secrets.xcconfig.example` เมื่อรันลงเครื่องจริง |
| **รัน Cloud Backend + Tests** | `pip install -r requirements-server.txt && python -m uvicorn backend.app:app --port 8080` | รันชุดทดสอบด้วย `python -m pytest -q tests` |

---

## 10. ข้อจำกัดของระบบ & แผนพัฒนาต่อ (Limitations & Roadmap)

### ข้อจำกัดที่ระบุไว้อย่างตรงไปตรงมา (Scientific Boundaries)
1. **การประเมินแบบ 2D Area Proportion:** วัดพื้นที่ผิวที่มองเห็นบนจาน ไม่ใช่การชั่งน้ำหนักกรัมหรือวัดพลังงานเป็นแคลอรี อาหารที่ซ้อนทับหลายชั้นหรือจมในน้ำแกง (เช่น ต้มข่าไก่ `MAE 24.7`, ต้มยำ `23.6`, โจ๊ก `23.0`) ยังมีค่า error สูงกว่าจานข้าวราดปกติ (`FoodCal MAE 3.19`)
2. **ไขมันและน้ำตาลละลาย:** ไขมัน (หมู่ 5) และน้ำตาลในซอส/เครื่องปรุงมองไม่เห็นเป็นพื้นที่ จึงไม่สามารถวัดจาก Segmentation 2D โดยตรง
3. **วัตถุประสงค์ใช้งาน:** เป็นเครื่องมือติดตามพฤติกรรมและสร้างสมดุลโภชนาการประจำวัน **ไม่ใช่อุปกรณ์ทางการแพทย์หรือเครื่องมือวินิจฉัยโรค**

### แผนพัฒนาต่อในระยะถัดไป (Post-Pitch Roadmap)
1. **Hardware Production Queue & Display:** เพิ่ม **microSD Store-and-Forward Queue** บน `ESP32-S3-CAM` เต็มรูปแบบเวลาเดินออกห่างจากมือถือ + Background BLE Auto-Drain และส่งผล `WearableOverview` (`{ veg, carb, protein, dateFrom, dateTo }`) ไปแสดงบนจอบอร์ดฮาร์ดแวร์
2. **ยกระดับความแม่นยำเมนูแกง/โจ๊ก/น้ำ:** เก็บภาพจริงจากกล้องห้อยคอ (`ESP32-S3-CAM`) และสมาร์ทโฟนเพิ่มในหมวดเมนูซุป/โจ๊ก/ยำ (`TomKhaGai`, `Joke`, `YamWoonSen`) เพื่อทำ Fine-tune รอบถัดไป
3. **Ecosystem & Health Integration:** เตรียมปล่อย Production บน **App Store (iOS)**, **Google Play Store (Android APK/AAB)** และต่อยอดเชื่อมข้อมูลสุขภาพต่อเนื่อง (เช่น CGM / แนวโน้มระดับน้ำตาลหลังมื้ออาหาร) สำหรับคลินิกและศูนย์ดูแลผู้สูงอายุ
