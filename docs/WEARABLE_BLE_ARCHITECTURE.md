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

## 3. โปรโตคอล BLE GATT ที่ล็อกตรงกัน (BLE v2: ESP32-S3 ↔ iOS / Web / Android)

ชิป **ESP32-S3** รองรับ **Bluetooth 5.0 LE** (ใช้ `NimBLE-Arduino` ที่กิน RAM น้อยกว่า Bluedroid ~50%) โดยกำหนด GATT Service และโปรโตคอล **BLE v2** (รองรับคิวภาพออฟไลน์ + ซิงก์เวลา + ACK กันซ้ำ, backward-compatible กับ v1) ดังนี้:

- **Device Advertised Name:** `KinWhy-Cam-XXXX` *(4 ตัวท้ายจาก Chip/MAC HEX; ใส่ Service UUID ลงใน Primary Advertising Packet)*
- **`KINWHY_SERVICE_UUID`:** `9a520001-7c3d-4e92-b1a0-8f4d2e6c0001`
- **`PHOTO_CHAR_UUID` (`NOTIFY`):** `9a520002-7c3d-4e92-b1a0-8f4d2e6c0001` — ท่อส่ง Metadata + ไฟล์ JPEG แบบแบ่งก้อน
- **`CTRL_CHAR_UUID` (`WRITE | WRITE_NR | NOTIFY`):** `9a520003-7c3d-4e92-b1a0-8f4d2e6c0001` — คำสั่งควบคุม ซิงก์เวลา และ ACK

### 3.1 ลำดับการทำงานตอนเชื่อมต่อ (Connection & Time Sync)

1. มือถือ (iOS / Android Capacitor / Web Bluetooth) เชื่อม GATT แล้วจะเขียน **`TM:<unix_utc_seconds>`** (ASCII UTF-8 เช่น `TM:1797140461`) ไปที่ `CTRL_CHAR_UUID` **ก่อน** เปิด `startNotifications(PHOTO_CHAR_UUID)`
2. เมื่อบอร์ดได้รับ `TM:<unix_utc>` ให้ตั้ง/อัปเดตนาฬิกาภายใน (`nowUtc`) และปิดหน้าต่างช่วงออฟไลน์ของรูปที่ค้างอยู่ในคิว (ถ้ามี)
3. หลังมือถือเปิดรับ Notify บน `PHOTO_CHAR_UUID` แล้ว บอร์ดจึงเริ่มทยอยส่งรูปในคิวทีละรูป

### 3.2 โครงสร้างแพ็กเก็ตบน `PHOTO_CHAR_UUID` (Big-Endian)

1. **Metadata Header Packet (`seq = 0xFFFE`, ความยาว 15 bytes — ส่งก่อน `seq = 0x0000` ของแต่ละรูป):**

| Byte Offset | ชนิดข้อมูล | ฟิลด์ | คำอธิบาย |
|---|---|---|---|
| `0..1` | `uint16 BE` | `0xFFFE` | Header marker |
| `2..5` | `uint32 BE` | `photoId` | รหัสรูปไม่ซ้ำบนบอร์ด (`> 0`, ใช้จับคู่ลบคิวตอนได้ `AK`) |
| `6` | `uint8` | `timeKind` | `0 = EXACT` (เวลาถ่ายจริง), `1 = RANGE` (ช่วงเวลาถ่าย), `2 = UNKNOWN` (เวลาไม่ชัด) |
| `7..10` | `uint32 BE` | `fromUtc` | Unix UTC วินาที (`0` ถ้าไม่มี) |
| `11..14` | `uint32 BE` | `toUtc` | Unix UTC วินาที (ใช้คู่กับ `fromUtc` เมื่อ `timeKind = 1`) |

2. **Data Chunks (`seq = 0x0000 .. 0xFFFD`):**
   - `[0..1]` `uint16 BE seq` (เริ่มจาก `0x0000` เรียงต่อเนื่อง) + `[2..N]` ไบต์ของ JPEG ดิบ (`min(MTU-5, 500)` หรือ `240 bytes`, pacing `~8 ms`)
3. **End-of-Frame Marker (`seq = 0xFFFF`, ความยาว 10 bytes):**
   - `[0..1]` `0xFFFF` + `[2..5]` `uint32 BE totalLen` + `[6..9]` `uint32 BE` **IEEE 802.3 CRC32** (`poly 0xEDB88320`)

### 3.3 การจัดวันเวลาไทย (`Asia/Bangkok`) และการตอบ `AK`

- **การจัดวันที่ในแอป:**
  - `timeKind = 0` (`EXACT`): ใช้ `fromUtc` เป็นเวลาถ่ายจริงและจัดเข้าวันตามเวลาไทย (`UTC+7`)
  - `timeKind = 1` (`RANGE`): ถ้า `fromUtc` และ `toUtc` อยู่ใน **วันเดียวกัน** (เวลาไทย) จัดเข้าวันนั้นพร้อมแสดงช่วงเวลา; ถ้า **คร่อมวัน** แอปจะติดป้าย `ยืนยันวัน` ในหน้าประวัติให้ผู้ใช้กดเลือกวัน
  - `timeKind = 2` (`UNKNOWN`) หรือไม่มี `0xFFFE`: แอปผูกกับช่วง `{เวลาเชื่อม BLE ครั้งล่าสุด – เวลาปัจจุบัน}` และติด `ยืนยันวัน` หากช่วงคร่อมวันหรือยังไม่มีเวลาตั้งต้น
- **การส่งคำยืนยัน `AK` จากแอปกลับบอร์ด (`CTRL_CHAR_UUID`):**
  - แอปตรวจ Length + JPEG SOI/EOI + `CRC32` และ **บันทึกรูปลงเครื่องเสร็จก่อน** จึงส่งข้อความ ASCII UTF-8 รูปแบบ **`AK:<photoId>:<CRC32_HEX8>`** (8 หลักตัวพิมพ์ใหญ่ เช่น `AK:42:9F8E7D6C`) กลับทาง `CTRL_CHAR_UUID`
  - **กันรูปซ้ำ:** หากบอร์ดส่งรูปเดิมซ้ำเพราะยังไม่ได้ `AK` ในรอบก่อน เมื่อแอปตรวจเจอคู่ `photoId:CRC32` ที่เคยบันทึกแล้ว แอปจะไม่สร้างมื้อซ้ำ และตอบ `AK:<photoId>:<CRC32_HEX8>` กลับทันทีเพื่อให้บอร์ดลบออกจากคิวได้อย่างปลอดภัย

### 3.4 สเปก Overview Summary สำหรับแสดงบนจอบอร์ด (Phase ถัดไป)

แอปรวมผลมื้ออาหาร (`status == done && isFood`) ตามช่วงวันที่ในเวลาไทยผ่าน `buildWearableOverview` (Web/Android: `web/src/lib/plate.ts`) และ `NutritionEngine.wearableOverview` (iOS: `ios/KinWhyAI/Models/NutritionEngine.swift`) ได้โครงสร้างพร้อมส่ง:

```json
{
  "veg": 48,
  "carb": 27,
  "protein": 25,
  "dateFrom": "2026-12-13",
  "dateTo": "2026-12-13"
}
```

- `veg`, `carb`, `protein` เป็นจำนวนเต็มเปอร์เซ็นต์ (ผลรวมเท่ากับ `100` เมื่อมีข้อมูล, `0` เมื่อยังไม่มีมื้ออาหาร)
- `dateFrom`, `dateTo` ใช้รูปแบบ `YYYY-MM-DD` (เวลาไทย) — หากเป็นวันเดียวทั้งสองฟิลด์จะตรงกัน

### 3.5 ตัวอย่าง C++ / NimBLE Reference สำหรับฝั่ง ESP32-S3

```cpp
// 1) รับ TM:<unix_utc> และ AK:<photoId>:<CRC32_HEX8> บน CTRL Characteristic onWrite
void onCtrlWrite(const std::string& val) {
  if (val.rfind("TM:", 0) == 0) {
    uint32_t nowUtc = strtoul(val.c_str() + 3, nullptr, 10);
    setSystemTimeAndClosePendingRange(nowUtc);
  } else if (val.rfind("AK:", 0) == 0) {
    uint32_t photoId = 0;
    uint32_t crc = 0;
    if (sscanf(val.c_str(), "AK:%u:%X", &photoId, &crc) == 2) {
      deleteQueuedPhotoIfMatches(photoId, crc);
    }
  } else if (val == "CAP") {
    triggerLiveCapture();
  }
}

// 2) ส่ง 15-byte 0xFFFE Metadata Header ก่อนส่ง Chunk 0x0000
void sendPhotoHeader(NimBLECharacteristic* pPhotoChar, uint32_t photoId, uint8_t timeKind, uint32_t fromUtc, uint32_t toUtc) {
  uint8_t hdr[15] = {0};
  hdr[0] = 0xFF; hdr[1] = 0xFE;
  hdr[2] = (photoId >> 24) & 0xFF; hdr[3] = (photoId >> 16) & 0xFF; hdr[4] = (photoId >> 8) & 0xFF; hdr[5] = photoId & 0xFF;
  hdr[6] = timeKind; // 0=EXACT, 1=RANGE, 2=UNKNOWN
  hdr[7] = (fromUtc >> 24) & 0xFF; hdr[8] = (fromUtc >> 16) & 0xFF; hdr[9] = (fromUtc >> 8) & 0xFF; hdr[10] = fromUtc & 0xFF;
  hdr[11] = (toUtc >> 24) & 0xFF;  hdr[12] = (toUtc >> 16) & 0xFF;  hdr[13] = (toUtc >> 8) & 0xFF;  hdr[14] = toUtc & 0xFF;
  pPhotoChar->setValue(hdr, sizeof(hdr));
  pPhotoChar->notify();
  delay(8);
}
```

> คู่มือฮาร์ดแวร์เดิมดูได้ที่ [KinWhy-ESP32-BLE-Hardware-Spec.pdf](KinWhy-ESP32-BLE-Hardware-Spec.pdf)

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
