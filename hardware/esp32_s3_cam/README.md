# คู่มือเชื่อมต่อ ESP32-S3-CAM กับ KinWhy AI

โปรเจกต์มีเฟิร์มแวร์ 2 โหมดให้เลือกแฟลชลงบอร์ด:

1. **โหมดหลัก BLE Companion (แนะนำสำหรับแอป iOS Native):** [kinwhy_cam_ble.ino](kinwhy_cam_ble.ino)
   - ส่งภาพ VGA JPEG ตรงเข้าแอป **KinWhy AI (SwiftUI + CoreBluetooth)** บน iPhone 15 โดยไม่ต้องตั้งค่า Wi-Fi Hotspot
2. **โหมดสำรอง Wi-Fi HTTPS:** [kinwhy_cam.ino](kinwhy_cam.ino) *(เก็บไว้เป็น Backup ตามเดิม)*

---

## 1. โหมด BLE (`kinwhy_cam_ble.ino`)

### การติดตั้งและตั้งค่าใน Arduino IDE
1. ติดตั้งไลบรารี **`NimBLE-Arduino`** (โดย `h2zero`) ผ่าน `Sketch → Include Library → Manage Libraries...`
2. เลือกบอร์ดให้ตรงรุ่น (เช่น `XIAO_ESP32S3` หรือ `ESP32S3 Dev Module`) และเลือก `#define BOARD_...` ด้านบนของไฟล์ `.ino`
3. **เปิด PSRAM:** `Tools → PSRAM → OPI PSRAM`
4. แฟลชไฟล์ [kinwhy_cam_ble.ino](kinwhy_cam_ble.ino) ลงบอร์ด — บอร์ดจะโฆษณาชื่อ **`KinWhy-Cam-XXXX`**

### สัญญาณไฟ LED (โหมด BLE)
- **กระพริบ 2 ครั้งตอนเปิดเครื่อง:** กล้องและ BLE พร้อมเชื่อมต่อ
- **ติดสั้น 1 ครั้ง:** ถ่ายและส่งภาพผ่าน BLE พร้อม CRC32 ครบสมบูรณ์
- **กระพริบ 3 ครั้งเร็ว:** กดปุ่มถ่ายตอนที่ยังไม่ได้เชื่อมแอป iOS
- **กระพริบ 4–5 ครั้ง:** กล้องถ่ายไม่สำเร็จ / init กล้องไม่ผ่าน (เช็ก PSRAM หรือสายแพกล้อง)

---

## 2. โหมด Wi-Fi Backup (`kinwhy_cam.ino`)

### การตั้งค่าใน Arduino IDE
1. เลือกบอร์ดให้ตรงรุ่นและ `#define BOARD_...` ด้านบนของไฟล์
2. **เปิด PSRAM:** `Tools → PSRAM → OPI PSRAM` *(ถ้าไม่เปิด `WiFiClientSecure` จะ RAM ไม่พอตอนเชื่อม HTTPS)*
3. ตั้งค่า Wi-Fi และ Cloud:
   - `WIFI_SSID` / `WIFI_PASS`: ต้องเป็น **Wi-Fi 2.4 GHz เท่านั้น** (ถ้าใช้ Hotspot จาก iPhone ให้เปิด **Maximize Compatibility**)
   - `SERVER_HOST`: โดเมนของ Cloud Server (เช่น `kinwhy-api.up.railway.app` ไม่ต้องใส่ `https://`)
   - `ACCESS_CODE`: ใส่เฉพาะถ้าเซิร์ฟเวอร์ตั้ง `APP_ACCESS_CODE`

### สัญญาณไฟ LED (โหมด Wi-Fi)
- กดปุ่มที่ `PIN_BTN` → กล้องถ่ายภาพ JPEG (`640×480`, ~35–55 KB) แล้วยิง `HTTPS POST` ไปที่ `/api/analyze-image?compact=1&source=device`
  - **กระพริบ 3 ครั้งเร็ว:** ไม่พบอาหาร (`is_food: false`)
  - **ติดยาว 1 ครั้ง:** อาหารสมดุล (`score >= 70`)
  - **กระพริบ 2 ครั้ง:** พบอาหาร (`score < 70`)

### ทดสอบฝั่ง Local (ก่อนขึ้น Cloud)
ถ้าทดสอบในวง Wi-Fi เดียวกันกับโน้ตบุ๊กที่รัน `uvicorn backend.app:app --host 0.0.0.0 --port 8000` ให้เปลี่ยน `WiFiClientSecure` เป็น `WiFiClient` และตั้ง `SERVER_PORT = 8000` ครับ
