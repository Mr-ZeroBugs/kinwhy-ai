# KinWhy AI

ถ่ายภาพจานอาหารเพื่อประเมินสัดส่วน **ผัก · ข้าว-แป้ง · โปรตีน** เทียบสูตรจานสุขภาพ **2:1:1** (และโปรไฟล์ทางเลือก `1.5:1.5:1` / `1:2:1`) พร้อมงบดุลสะสมรายวัน โหมดครอบครัว/ผู้ดูแล และกล้องห้อยคอ **ESP32-S3 BLE** ที่ใช้งานได้ทั้งตอนออนไลน์และออฟไลน์

**ใช้งานจริงบนเว็บ (PWA):** https://kinwhy-ai.vercel.app

| ส่วนประกอบ | อยู่ที่ | สถานะ |
|---|---|---|
| **Web PWA (Next.js 15)** | [`web/`](web/) → Vercel | ออนไลน์แล้ว · UI แบบ 1:1 กับ iOS, Supabase Auth & Caregiver Sync, Web Bluetooth BLE v2, Fallback ONNX WASM (`v8-fp16`) |
| **iOS Native App (SwiftUI)** | [`ios/KinWhyAI/`](ios/KinWhyAI/) | พร้อมบิลด์ด้วย Xcode · CoreBluetooth BLE v2 (`TM`/`0xFFFE`/`AK`), ONNX Runtime ในเครื่อง (`segformer_v8_fp16`), Offline Auto-Sync |
| **Android Native App (Capacitor)** | [`web/android/`](web/android/) | ห่อจาก `web/` พร้อม [`KinWhyONNXPlugin.kt`](web/android/app/src/main/java/ai/kinwhy/app/KinWhyONNXPlugin.kt) (ONNX v8 ในเครื่อง), Native Camera & Native BLE v2 (`@capacitor-community/bluetooth-le`) |
| **Cloud Inference API (FastAPI)** | [`backend/`](backend/) + [`Dockerfile`](Dockerfile) → Railway | ออนไลน์ที่ `https://kinwhy-ai-production.up.railway.app` (`/api/health` → **`v8-fp16`**) รันคู่ Decision Layer (`jev-latest`) |
| **กล้องห้อยคอ (ESP32-S3-CAM)** | [`hardware/esp32_s3_cam/`](hardware/esp32_s3_cam/) | เชื่อมต่อผ่าน **BLE Protocol v2** ดูสเปกใน [`docs/WEARABLE_BLE_ARCHITECTURE.md`](docs/WEARABLE_BLE_ARCHITECTURE.md) |

---

## สถาปัตยกรรมและการทำงาน (Online Main + On-Device Fallback)

```text
  ภาพอาหาร (กล้องมือถือ / คลังรูป / กล้องห้อยคอ ESP32-S3 BLE v2)
         │
         ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │ 1. โหมดออนไลน์ (ค่าเริ่มต้นเมื่อมีเน็ต + Cloud พร้อมใช้งาน)              │
  │    POST /api/analyze-image → Railway FastAPI                        │
  │    • SegFormer-B2 v8_fp16 (Knowledge Distillation จาก B5-640)       │
  │    • Decision Layer (แยกอาหาร/ไม่ใช่อาหาร, มื้อหลัก/ของว่าง, คำแนะนำ)   │
  │                                                                     │
  │ 2. โหมดในเครื่อง / ออฟไลน์ (Fallback อัตโนมัติเมื่อไม่มีเน็ตหรือช้า)     │
  │    • iOS: ONNX Runtime (CoreML/CPU)                                 │
  │    • Android: KinWhyONNXPlugin.kt (NNAPI/CPU)                       │
  │    • Web: onnxruntime-web (Web Worker WASM)                         │
  └─────────────────────────────────────────────────────────────────────┘
         │
         ▼
  บันทึกผลในเครื่อง (LocalStore / IndexedDB) ⇄ ซิงก์ Supabase Storage + Caregiver RLS
```

---

## หลักโภชนาการและโมเดล Segmentation (`v8`)

- **อาหารหลัก 5 หมู่** (กระทรวงสาธารณสุข): เนื้อสัตว์/ไข่/นม/ถั่ว · ข้าว/แป้ง/เผือก/มัน · ผัก · ผลไม้ · ไขมัน *(ไขมันที่ละลายในอาหารมองไม่เห็นเป็นพื้นที่ จึงให้คำแนะนำเสริม)*
- **โปรไฟล์จานสุขภาพ:** `2:1:1` (ผัก 50% · แป้ง 25% · โปรตีน 25%), `1.5:1.5:1`, และ `1:2:1`
- **คะแนนสมดุล 2:1:1:** `100 × (1 − ผลรวมส่วนต่างจากเป้า / 150)`
- **ถ่วงน้ำหนักมื้ออาหารรายวัน:** มื้อหลักน้ำหนัก `1.0` · ของว่างน้ำหนัก `0.35`
- **10 คลาสของโมเดล `segformer_v8_fp16.onnx` (`512×512`, `~53 MB`):**
  `background`, `rice`, `other_starch`, `animal_protein`, `egg`, `plant_protein`, `vegetable`, `fruit`, `sweets`, `liquid` *(ไม่นับ `background` และ `liquid` เข้าสัดส่วนจาน)*

ดูไฟล์ตั้งค่ากลางได้ที่ [`public/models/model.json`](public/models/model.json), [`backend/nutrition.py`](backend/nutrition.py), [`web/src/lib/plate.ts`](web/src/lib/plate.ts), และ [`ios/KinWhyAI/Models/NutritionEngine.swift`](ios/KinWhyAI/Models/NutritionEngine.swift)

---

## โครงสร้างโปรเจกต์

```text
web/                  Next.js 15 App Router (Vercel PWA + Capacitor WebView source)
  src/app/            หน้าหลัก (/), ประวัติ (/history), การดูแล (/care), โปรไฟล์ (/settings), รายละเอียดมื้อ (/meal/[id])
  src/lib/ble.ts      Web Bluetooth + Capacitor Native BLE v2 (TM / 0xFFFE / AK / CRC32)
  android/            โปรเจกต์ Android (Capacitor + KinWhyONNXPlugin.kt + Adaptive Launcher Icons)
ios/KinWhyAI/         Native SwiftUI App (CoreBluetooth BLE v2, ORTBridge ONNX, Supabase Auth & RLS)
backend/              FastAPI Server (POST /api/analyze-image, GET /api/health, SSE /api/device/stream)
hardware/             เฟิร์มแวร์กล้อง ESP32-S3-CAM
training/             สคริปต์เตรียมข้อมูล, Teacher SegFormer-B5 640×640, Knowledge Distillation → v8_fp16
docs/                 คู่มือระบบฉบับเต็ม (KINWHY_AI_COMPLETE_GUIDE.md), สเปก BLE v2, คู่มือบิลด์ Android และเทรน B5
tests/                ชุดทดสอบ Python (pytest)
```

---

## คำสั่งรันและพัฒนา

### 1. Web PWA (`web/`)

```bash
cd web
npm install
npm run dev      # รันที่ http://localhost:3000
npm run build    # ทดสอบ production build
```

### 2. Android APK (Capacitor + Windows/Android Studio)

```bash
cd web
npm run build:cap   # Static export (CAPACITOR_BUILD=1) + sync ไฟล์และโมเดลเข้า web/android/
```

รายละเอียดการตั้งค่า Environment และบิลด์ `.apk` ดูใน [`docs/WINDOWS_ANDROID_CAPACITOR_HANDOFF.md`](docs/WINDOWS_ANDROID_CAPACITOR_HANDOFF.md)

### 3. Cloud Backend (`backend/`) & Tests (`tests/`)

```bash
pip install -r requirements-server.txt
python -m uvicorn backend.app:app --port 8080
python -m pytest -q tests
```

| ตัวแปรสภาพแวดล้อมของ Backend | ค่าเริ่มต้นใน Dockerfile | ความหมาย |
|---|---|---|
| `FOOD_MODEL_ONNX` | `/app/model/segformer_v8_fp16.onnx` | พาธไฟล์โมเดล ONNX |
| `FOOD_MODEL_META` | `/app/model/model.json` | ไฟล์เมทาดาต้าคลาสและ normalization |
| `PRELOAD_MODEL` | `1` | โหลดโมเดลทันทีตอนเปิดเซิร์ฟเวอร์ |
| `APP_ACCESS_CODE` | (ว่าง = ไม่บังคับ) | รหัสผ่านสำหรับ header `X-Access-Code` |

### 4. iOS (`ios/KinWhyAI.xcodeproj`)

เปิด `ios/KinWhyAI.xcodeproj` ใน Xcode 16+ (ต้องมี `ios/Secrets.xcconfig` จาก `ios/Secrets.xcconfig.example`) แล้วบิลด์ลงเครื่องจริงเพื่อทดสอบกล้องและ CoreBluetooth

---

## เอกสารเพิ่มเติม (สำหรับทีมฮาร์ดแวร์และนักพัฒนา)

- **สเปก ESP32-S3 BLE Protocol v2 (`TM`, `0xFFFE`, `AK`, Overview):** [`docs/WEARABLE_BLE_ARCHITECTURE.md`](docs/WEARABLE_BLE_ARCHITECTURE.md)
- **คู่มือบิลด์ Android Capacitor & Native ONNX:** [`docs/WINDOWS_ANDROID_CAPACITOR_HANDOFF.md`](docs/WINDOWS_ANDROID_CAPACITOR_HANDOFF.md)
- **คู่มือเทรน Teacher B5 + Knowledge Distillation v8:** [`docs/VAST_AI_B5_TEACHER_GUIDE.md`](docs/VAST_AI_B5_TEACHER_GUIDE.md)
- **คู่มือและรายงานเทคนิคฉบับเต็ม:** [`docs/KINWHY_AI_COMPLETE_GUIDE.md`](docs/KINWHY_AI_COMPLETE_GUIDE.md)

---

## ข้อจำกัดของระบบ

- ระบบประเมิน **สัดส่วนพื้นที่ที่มองเห็นบนจาน** ไม่ใช่การชั่งน้ำหนักกรัมหรือคำนวณแคลอรีโดยตรง อาหารที่ซ้อนทับกันหรือจมในน้ำแกงจะนับตามพื้นที่ที่มองเห็นในภาพเท่านั้น
- ผลลัพธ์ใช้เพื่อช่วยติดตามสมดุลโภชนาการทั่วไป ไม่ใช่เครื่องมือวินิจฉัยหรือสั่งการรักษาทางการแพทย์
