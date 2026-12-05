# คู่มือเชื่อมต่อ ESP32-S3-CAM กับ KinWhy AI Cloud

ไฟล์โค้ด: [kinwhy_cam.ino](kinwhy_cam.ino)

## การตั้งค่าใน Arduino IDE (สำคัญมาก)
1. เลือกบอร์ดให้ตรงรุ่น (เช่น `XIAO_ESP32S3` หรือ `ESP32S3 Dev Module`) และเลือก `#define BOARD_...` ด้านบนของไฟล์ `.ino`
2. **เปิด PSRAM:** `Tools → PSRAM → OPI PSRAM` *(ถ้าไม่เปิด `WiFiClientSecure` จะ RAM ไม่พอตอนเชื่อม HTTPS)*
3. ตั้งค่า Wi-Fi และ Cloud:
   - `WIFI_SSID` / `WIFI_PASS`: ต้องเป็น **Wi-Fi 2.4 GHz เท่านั้น** (ถ้าใช้ Hotspot จาก iPhone ให้เปิด **Maximize Compatibility**)
   - `SERVER_HOST`: โดเมนของ Cloud Server (เช่น `kinwhy-api.up.railway.app` ไม่ต้องใส่ `https://`)
   - `ACCESS_CODE`: ใส่เฉพาะถ้าเซิร์ฟเวอร์ตั้ง `APP_ACCESS_CODE`

## การทำงานและสัญญาณไฟ LED
- กดปุ่มที่ `PIN_BTN` → กล้องถ่ายภาพ JPEG (`640×480`, ~35–55 KB) แล้วยิง `HTTPS POST` ไปที่ `/api/analyze-image?compact=1&source=device`
- Server รัน `SegFormer-B2` และผลจะเด้งขึ้นหน้าเว็บโหมด Live ทันที พร้อมส่ง JSON สั้นๆ กลับมาให้บอร์ด:
  - **กระพริบ 3 ครั้งเร็ว:** ไม่พบอาหาร (`is_food: false`)
  - **ติดยาว 1 ครั้ง:** อาหารสมดุล (`score >= 70`)
  - **กระพริบ 2 ครั้ง:** พบอาหาร (`score < 70`, แนะนำดูคำแนะนำบนหน้าเว็บ)

## ทดสอบฝั่ง Local (ก่อนขึ้น Cloud)
ถ้าทดสอบในวง Wi-Fi เดียวกันกับโน้ตบุ๊กที่รัน `uvicorn backend.app:app --host 0.0.0.0 --port 8000` ให้เปลี่ยน `WiFiClientSecure` เป็น `WiFiClient` และตั้ง `SERVER_PORT = 8000` ครับ
