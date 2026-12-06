# KinWhy AI — Companion-First BLE Offline Architecture (Production Roadmap)

สถาปัตยกรรมรุ่น Production สำหรับกล้องห้อยคอ **ESP32-S3-CAM** ที่ทำให้ **ใช้งานได้แม้ไม่มีอินเทอร์เน็ต ไม่ต้องตั้งค่า Wi-Fi บ้าน และต้นทุนประมวลผล 0 บาท/รูป** โดยใช้สมาร์ทโฟนที่อยู่ในกระเป๋าของผู้ใช้เป็นตัวประมวลผล AI และเป็นเกตเวย์เชื่อมต่อคลาวด์ (รูปแบบเดียวกับ Ray-Ban Meta, Apple Watch และ OpenGlass)

---

## 1. แนวคิดหลัก (ทำไมต้องเป็น Companion-First BLE)

| ข้อจำกัดเดิม (`ESP32 → Wi-Fi → Cloud`) | แนวทางใหม่ (`ESP32 → BLE → มือถือ → Online Main / Offline Fallback`) |
|---|---|
| ไม่มีเน็ต / อยู่นอกบ้านแล้วถ่ายส่งไม่เข้า | **ถ่ายเข้ามือถือได้เสมอ (Offline-safe):** มือถือรัน `SegFormer v7_fp16` เองเมื่อไม่มีเน็ต (**0 บาท/รูป**) |
| ผู้สูงอายุต้องตั้งค่า Wi-Fi / Hotspot ที่บอร์ด | **จับคู่ Bluetooth ครั้งเดียว** (Auto-reconnect) ไม่ต้องตั้งค่า Wi-Fi บ้านหรือ Hotspot |
| ต้องส่งรูปตรงจากบอร์ดขึ้นเซิร์ฟเวอร์เท่านั้น | **มือถือเป็น Smart Gateway:** ถ้ามีเน็ตจะเรียก **Jev Decision Layer + Cloud/Local SegFormer** แล้วลง Supabase ทันที |
| ถ้ารัน AI บนชิปกล้อง ชิป NPU จะใหญ่ ร้อน แพง | บอร์ด **ESP32-S3 (~300–500 บาท)** เบา ห้อยคอได้ทั้งวัน แบตอึด |

> **ช่วง Pitch (17 ธ.ค.):** ใช้โหมด `ESP32 → Wi-Fi Hotspot → Railway Cloud → Web` (`hardware/esp32_s3_cam/kinwhy_cam.ino`) เพื่อให้รันบน Web PWA ได้ทันที (iOS Safari ปิด Web Bluetooth API)  
> **รุ่น Production หลัง Pitch:** ใช้ **Native Companion App (`mobile/`) + BLE 5.0 GATT Chunking** ตามเอกสารนี้

---

## 2. สถาปัตยกรรมและ Workflow (End-to-End)

```mermaid
flowchart TD
    A["กดปุ่มถ่ายบนกล้องห้อยคอ (ESP32-S3-CAM)"] --> B["ถ่ายภาพ VGA 640x480 JPEG (~25-40 KB ใน PSRAM)"]
    B --> C{"มือถืออยู่ในระยะ BLE (~10 เมตร)?"}
    C -- "ไม่พบมือถือ" --> D["บันทึกลง microSD Card (Offline Queue)"]
    D -. "เมื่อเดินกลับมาใกล้มือถือ" .-> E
    C -- "เชื่อมต่ออยู่" --> E["หั่นไฟล์ทีละ 240-500 bytes ส่งผ่าน BLE GATT Notify"]
    E --> F["แอปมือถือ KinWhy (react-native-ble-plx) ประกอบกลับเป็น JPEG"]
    F --> G{"มือถือออนไลน์อยู่หรือไม่?"}
    G -- "Online (Main Mode)" --> H1["Jev Decision Layer (timeout 1.2s): ใช่ภาพอาหารไหม + มื้อหลัก/ของว่าง?"]
    G -- "Online (Main Mode)" --> H2["SegFormer-B2 v7_fp16 (Cloud หรือในเครื่อง): แยกพิกเซล 11 คลาสอาหาร"]
    H1 --> I["รวมผล (OOD Guard + Weight 1.0/0.35 + คะแนนโปรไฟล์จาน)"]
    H2 --> I
    G -- "Offline / Timeout (Fallback)" --> J["ข้าม Jev -> รัน SegFormer v7_fp16 ในเครื่อง 100% (0 บาท/รูป)"]
    I --> K["บันทึกสัดส่วน คะแนน น้ำหนักมื้อ + รูปย่อ (~80-120 KB) ลง Supabase Private Storage (RLS)"]
    J -. "เก็บในเครื่องก่อน แล้วซิงก์ขึ้นบัญชีเมื่อมีเน็ต" .-> K
    K --> L["ย้อนดูบน History Calendar ได้ทุกเครื่อง + แจ้งผู้ดูแล (Signed URLs)"]
```

---

## 3. โปรโตคอล BLE GATT (ESP32-S3 ↔ แอปมือถือ)

ชิป **ESP32-S3** รองรับ **Bluetooth 5.0 LE** (ใช้ `NimBLE-Arduino` ที่กิน RAM น้อยกว่า Bluedroid ~50%) โดยกำหนด GATT Service ดังนี้:

- **`KINWHY_SERVICE_UUID`**: บริการหลักของกล้อง KinWhy (โฆษณาชื่อ `KinWhy-Cam-XXXX` จาก Chip ID)
- **`PHOTO_CHAR_UUID` (`NOTIFY`)**: ท่อส่งไฟล์ภาพ JPEG แบบแบ่งก้อน (Chunking)
  - ขอขยาย MTU เป็น `247–512 bytes` ตอนเชื่อมต่อ (ความเร็วส่งจริง: `20–40 KB/s` บน iOS และ `50–100 KB/s` บน Android → ภาพขนาด `30 KB` ส่งเสร็จใน **~0.8–1.5 วินาที**)
  - โครงสร้างแพ็กเก็ตแต่ละก้อน:
    - `[0..1]` **2-byte Header (`uint16_t` big-endian):** เลขลำดับก้อน (`0x0000`, `0x0001`, ..., `0xFFFE`)
    - `[2..N]` **Payload:** ไบต์ของไฟล์ JPEG ดิบ
    - **End-of-Frame Marker:** ส่งแพ็กเก็ต Header `0xFFFF` ตามด้วยขนาดไฟล์รวม (`4 bytes`) + CRC32 (`4 bytes`) เพื่อตรวจความสมบูรณ์ก่อนส่งเข้าโมเดล AI
- **`CTRL_CHAR_UUID` (`WRITE / NOTIFY`)**: คำสั่งควบคุมและสถานะ
  - มือถือสั่งตั้งเวลา (UNIX timestamp sync), ขอรูปค้างใน microSD, หรือรับสถานะแบตเตอรี่

---

## 4. สิ่งที่ต้องเปลี่ยนเทียบกับระบบปัจจุบัน (What Changes vs Reused)

| ส่วนประกอบ | สถานะ | สิ่งที่ต้องทำ / เปลี่ยนเพื่อขึ้นระบบ BLE Companion |
|---|---|---|
| **1. Firmware กล้อง (`hardware/esp32_s3_cam/`)** | **ต้องเปลี่ยน** | เปลี่ยนจาก `WiFiClientSecure` POST HTTP เป็น **`NimBLE-Arduino` GATT Server** (หั่น `fb->buf` ทีละ ~240–500B) + เพิ่ม **microSD Store-and-Forward Queue** เผื่อตอนไม่มีมือถือใกล้ตัว |
| **2. แอปมือถือ (`mobile/` Expo)** | **ต้องสร้างต่อ** | ปัดฝุ่นแอป Native iOS/Android โดยเพิ่ม **`react-native-ble-plx`** (Auto-reconnect + ต่อชิ้น JPEG) และรัน **`onnxruntime-react-native`** ใช้โมเดล `v7_fp16` ในเครื่อง |
| **3. Cloud Backend (`backend/` บน Railway)** | **ทำงานร่วมกัน (Main Online)** | รับรูปจากแอปมือถือตอนออนไลน์ เพื่อรัน **`Jev` Decision Layer** (`OOD Food Guard` + `Main Meal / Snack`) คู่กับ `SegFormer v7_fp16` (ถ้าออฟไลน์ มือถือจะข้ามขั้นนี้ไปรันในเครื่องแทน) |
| **4. โมเดล AI (`v7_fp16` `55.7 MB`)** | **ใช้ต่อ 100%** | ใช้ไฟล์โมเดล `.onnx` และ `model.json` เดิม ไม่ต้องเทรนใหม่ |
| **5. สูตรโภชนาการ (`plate.ts` / `nutrition.py`)** | **ใช้ต่อ 100%** | 3 โปรไฟล์ (`2:1:1`, `1.5:1.5:1`, `1:2:1`), Weighted Daily Balance (`1.0 / 0.35`), คำแนะนำมื้อถัดไป ใช้ต่อได้เลย |
| **6. ฐานข้อมูล & Caregiver Web (`web/` + Supabase)** | **ใช้ต่อ 100%** | ใช้ตาราง `profiles`, `meals`, `caregiver_links`, RLS และเว็บ Next.js บน Vercel ต่อได้ทันที แค่ให้แอปมือถือยิงผลสัดส่วนที่วิเคราะห์แล้วเข้า Supabase |

---

## 5. แผนลำดับการย้ายสู่ Production BLE

1. **เฟส Pitch (วันนี้ – 17 ธ.ค.):** ใช้ `Web PWA (web/) + Railway Cloud + ESP32 Wi-Fi` สำหรับเดโมสดบนเวที
2. **เฟส Post-Pitch Week 1–2:**
   - พัฒนา firmware `kinwhy_cam_ble.ino` (`NimBLE` + CRC32 + microSD queue)
   - เพิ่ม BLE Manager ใน `mobile/` (`react-native-ble-plx` + Background Auto-reconnect)
3. **เฟส Post-Pitch Week 3:** เชื่อม `onnxruntime-react-native` กับ `segformer_v7_fp16.onnx` และซิงก์เข้า Supabase `meals` ให้ Caregiver Dashboard อัปเดตสดแบบ End-to-End
