# KinWhy AI — Companion-First BLE Architecture (Native iOS + ESP32-S3-CAM)

สถาปัตยกรรมสำหรับกล้องห้อยคอ **ESP32-S3-CAM** ที่ทำให้ **ใช้งานได้แม้ไม่มีอินเทอร์เน็ต ไม่ต้องตั้งค่า Wi-Fi บ้าน และต้นทุนประมวลผล 0 บาท/รูปเมื่อออฟไลน์** โดยให้กล้องห้อยคอทำหน้าที่ลดแรงเสียดทานสำหรับ **ผู้สูงอายุ / ผู้ป่วย NCDs** และส่งภาพเข้าสมาร์ทโฟน (**Native SwiftUI iOS App `ios/KinWhyAI`**) เพื่อวิเคราะห์และซิงก์ให้ **ลูกหลาน/แพทย์** ติดตามผลข้ามเครื่องผ่านรหัสครอบครัว

---

## 1. แนวคิดหลัก (ทำไมต้องเป็น Companion-First BLE)

| ข้อจำกัดเดิม (`ESP32 → Wi-Fi → Cloud`) | แนวทางใหม่ (`ESP32 → BLE → iPhone → Online Main / Offline Fallback`) |
|---|---|
| ไม่มีเน็ต / อยู่นอกบ้านแล้วถ่ายส่งไม่เข้า | **ถ่ายเข้ามือถือได้เสมอ (Offline-safe):** iPhone รัน `SegFormer v7_fp16` เองผ่าน **`LocalONNXAnalyzer.swift`** เมื่อไม่มีเน็ต (**0 บาท/รูป**) |
| ผู้สูงอายุต้องตั้งค่า Wi-Fi / Hotspot ที่บอร์ด | **ลูกตั้งค่าจับคู่ Bluetooth ครั้งเดียวจบ:** พ่อแม่แค่กดปุ่มบนกล้อง ไม่ต้องปลดล็อกมือถือหรือเรียนรู้เมนูซับซ้อน |
| ต้องส่งรูปตรงจากบอร์ดขึ้นเซิร์ฟเวอร์เท่านั้น | **มือถือเป็น Smart Gateway:** ถ้ามีเน็ตจะเรียก **TypeSafe `Jev` (`jev-latest`) ∥ `SegFormer v7_fp16`** แล้วซิงก์ขึ้น Supabase อัตโนมัติ |
| ถ้ารัน AI บนชิปกล้อง ชิป NPU จะใหญ่ ร้อน แพง | บอร์ด **ESP32-S3 (~300–500 บาท)** เบา ห้อยคอได้ทั้งวัน ช่วง Pitch ใช้ **OPI PSRAM** บนบอร์ดได้เลยโดย **ไม่ต้องใส่ SD Card** |

> **ช่วง Pitch (17 ธ.ค.):** ใช้ **BLE 5.0 GATT Chunking (`kinwhy_cam_ble.ino`) → แอป Native SwiftUI iOS (`ios/KinWhyAI`)** เป็นระบบหลัก (เก็บ `kinwhy_cam.ino` Wi-Fi ไว้เป็น Backup)  
> **รุ่น Production หลัง Pitch:** เพิ่ม **microSD Store-and-Forward Queue** เผื่อกรณีผู้สูงอายุเดินไปกินข้าวโดยไม่พกมือถือ + **Background BLE Auto-Drain**

---

## 2. สถาปัตยกรรมและ Workflow (End-to-End)

```mermaid
flowchart TD
    A["ผู้สูงอายุ: กดปุ่มถ่ายบนกล้องห้อยคอ (ESP32-S3-CAM)"] --> B["Flush stale frame + ถ่าย VGA 640x480 JPEG (~30-55 KB ใน OPI PSRAM)"]
    B --> C{"เชื่อม BLE กับมือถืออยู่หรือไม่?"}
    C -- "ไม่มีมือถือใกล้ (Post-Pitch: ลง microSD)" --> D["กระพริบ LED เตือน (รุ่น Post-Pitch เก็บลง microSD รอซิงก์อัตโนมัติ)"]
    D -. "เมื่อเดินกลับมาใกล้มือถือ" .-> E
    C -- "เชื่อมต่ออยู่ (Pitch Active Flow)" --> E["คำนวณ CRC32 + หั่นส่งทีละก้อน (~240B) ผ่าน BLE GATT Notify"]
    E --> F["BLECameraManager.swift (CoreBluetooth) ประกอบเป็น JPEG + ตรวจ Length & CRC32"]
    F --> G{"มือถือออนไลน์อยู่หรือไม่?"}
    G -- "Online (Main Mode)" --> H1["TypeSafe Jev (timeout 1.2s): ใช่ภาพอาหารไหม + มื้อหลัก/ของว่าง?"]
    G -- "Online (Main Mode)" --> H2["SegFormer-B2 v7_fp16 (รันขนาน): แยกพิกเซล 11 คลาสอาหาร"]
    H1 -- "is_food = false" --> H3["Early-Return: คัดภาพขยะออกทันที"]
    H1 -- "is_food = true" --> I["รวมผล (OOD Guard + Weight 1.0/0.35 + คะแนนโปรไฟล์จาน)"]
    H2 --> I
    G -- "Offline / Error Fallback" --> J["LocalONNXAnalyzer.swift: รัน SegFormer v7_fp16 ในเครื่อง 100% (0 บาท/รูป)"]
    I --> K["บันทึกสัดส่วน คะแนน น้ำหนักมื้อ + รูปย่อ ลง Supabase Private Storage (meal-photos RLS)"]
    J -. "NWPathMonitor Auto-Sync เมื่อกลับมามีเน็ต" .-> K
    K --> L["ลูกหลาน / แพทย์ (1 บัญชี/คน เชื่อมรหัส 6 หลัก) ดูรูป & ปฏิทิน 2:1:1 ข้ามเครื่องได้ทันที"]
```

---

## 3. โปรโตคอล BLE GATT ที่ล็อกตรงกัน (ESP32-S3 ↔ `BLECameraManager.swift`)

ชิป **ESP32-S3** รองรับ **Bluetooth 5.0 LE** (ใช้ `NimBLE-Arduino` ที่กิน RAM น้อยกว่า Bluedroid ~50%) โดยกำหนด GATT Service ที่ใช้จริงทั้งฝั่งฮาร์ดแวร์และ iOS ดังนี้:

- **Device Advertised Name:** `KinWhy-Cam-XXXX` *(4 ตัวท้ายจาก Chip/MAC HEX; ต้องใส่ Service UUID ลงใน Primary Advertising Packet)*
- **`KINWHY_SERVICE_UUID`:** `9a520001-7c3d-4e92-b1a0-8f4d2e6c0001`
- **`PHOTO_CHAR_UUID` (`NOTIFY`):** `9a520002-7c3d-4e92-b1a0-8f4d2e6c0001` — ท่อส่งไฟล์ภาพ JPEG แบบแบ่งก้อน
  - ตั้ง `NimBLEDevice::setMTU(517)` ตอนเชื่อมต่อ (ความเร็วส่งจริง: **~1–2 วินาที/ภาพ** ด้วย chunk `240 bytes` และ pacing `8 ms`)
  - โครงสร้างแพ็กเก็ตแต่ละก้อน:
    - **Data Chunk (`0x0000`..`0xFFFE`):** `[0..1]` `uint16_t` big-endian seq + `[2..N]` ไบต์ของ JPEG ดิบ
    - **End-of-Frame Marker (`10 bytes`):** `[0..1]` `0xFFFF` + `[2..5]` `uint32_t` big-endian ความยาวไฟล์รวม + `[6..9]` `uint32_t` big-endian **IEEE 802.3 CRC32** (`poly 0xEDB88320`)
- **`CTRL_CHAR_UUID` (`WRITE | WRITE_NR | NOTIFY`):** `9a520003-7c3d-4e92-b1a0-8f4d2e6c0001` — คำสั่งควบคุมและสถานะ (`CAP` สั่งถ่ายภาพจากแอป, `OK:SENT`, `ERR:CAPTURE`)

> คู่มือฮาร์ดแวร์ฉบับเต็มพร้อม C++ Reference Code และ Flowchart สำหรับทีมฮาร์ดแวร์ดูได้ที่ [KinWhy-ESP32-BLE-Hardware-Spec.pdf](KinWhy-ESP32-BLE-Hardware-Spec.pdf)

---

## 4. สถานะองค์ประกอบทั้งหมดในระบบ (Implementation Status)

| ส่วนประกอบ | สถานะ | รายละเอียดในโค้ดจริง |
|---|---|---|
| **1. Firmware กล้อง (`hardware/esp32_s3_cam/`)** | **พร้อมแฟลชทดสอบ (`kinwhy_cam_ble.ino`)** | `NimBLE-Arduino` + `OPI PSRAM` (ไม่ต้องใช้ SD Card ช่วง Pitch) + 2B seq + CRC32; คง `kinwhy_cam.ino` Wi-Fi ไว้เป็น Backup |
| **2. แอปมือถือ Native iOS (`ios/KinWhyAI/`)** | **สร้างครบแล้ว (SwiftUI + CoreBluetooth)** | `BLECameraManager.swift`, `CRC32.swift`, `LocalONNXAnalyzer.swift` (`ORTBridge.m` รัน `v7_fp16` 55.7 MB), `SupabaseService.swift`, `AppStore.swift` + `NWPathMonitor` Auto-Sync |
| **3. Cloud Backend (`backend/` บน Railway)** | **พร้อมใช้ + TypeSafe Jev Early-Return** | รัน **`TypeSafe Jev` (`jev-latest`, `TYPESAFE_API_KEY`)** ∥ **`SegFormer v7_fp16`** (`early-return` ทันทีเมื่อ `is_food=False`) |
| **4. สูตรโภชนาการ (`NutritionEngine.swift` / `nutrition.py`)** | **100% Parity** | 3 โปรไฟล์ (`2:1:1`, `1.5:1.5:1`, `1:2:1`), Weighted Daily Balance (`1.0 / 0.35`), คำแนะนำมื้อถัดไป |
| **5. ฐานข้อมูล & Caregiver (`Supabase RLS`)** | **พร้อมใช้ (1 บัญชี/คน + รหัส 6 หลัก)** | ตาราง `profiles`, `meals`, `caregiver_links` + Private Storage `meal-photos` (Signed URLs) สำหรับดูมื้อของพ่อแม่ข้ามเครื่อง |

---

## 5. แผนลำดับจาก Pitch สู่ Production

1. **เฟส Pitch (วันนี้ – 17 ธ.ค.):** `ESP32-S3-CAM (kinwhy_cam_ble.ino PSRAM)` → **BLE 5.0 GATT Chunking** → **Native SwiftUI iOS App (`ios/KinWhyAI`)** → `TypeSafe Jev ∥ SegFormer` / Offline ONNX Fallback → **Supabase Caregiver Sync**
2. **เฟส Post-Pitch (Production):**
   - เพิ่ม **microSD Store-and-Forward Queue** บน ESP32-S3 เผื่อเวลาผู้สูงอายุเดินห่างจากมือถือ + **Background BLE Auto-Drain**
   - ปล่อยแอปขึ้น **App Store (`ios/KinWhyAI`)** และขยายพอร์ต **Android Native** พร้อมตัวเลือก Senior Simple Light Mode
