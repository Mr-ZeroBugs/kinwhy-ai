# KinWhy AI — MacBook iOS (Capacitor + BLE) Handoff Guide

เอกสารนี้สรุปบริบททั้งหมดสำหรับ **AI Agent บนเครื่อง MacBook** เพื่อใช้พัฒนา **Native iOS App (Capacitor + CoreBluetooth)** บน **iPhone 15** และ **ESP32-S3 BLE Firmware** สำหรับรับภาพจากกล้องห้อยคอเข้าสู่แอป KinWhy AI ก่อนวัน Pitch (**17 ธันวาคม 2026**) แล้ว push กลับขึ้น Git ให้เครื่องหลักบน Windows ดึงไปใช้งานต่อ

---

## 1. Project Context & Goal (Pitch Deadline: 17 Dec 2026)

- **Repository:** `https://github.com/Mr-ZeroBugs/kinwhy-ai.git` (`origin/main`; เครื่องหลักบน Windows ใช้ local branch `v3-rebuild` track กับ `origin/main` — โปรด pull/push บน branch `main` ตามที่ผู้ใช้สั่ง)
- **Active Production Stack:**
  - **Web / App UI (`web/`):** Next.js 15 App Router, React 19, TypeScript, Tailwind v4, shadcn/ui-style components — Deploy บน **Vercel** (ตั้งค่า `Root Directory = web`, `web/vercel.json` -> `{"framework": "nextjs"}`)
  - **Backend Cloud (`backend/`):** FastAPI บน Railway (`SegFormer-B2 v7_fp16` ONNX `55.7 MB` + parallel Vision Decision Layer `Jev` / Flash-Lite `timeout=1.2s` สำหรับ OOD Food Guard และจำแนก `main_meal` vs `snack`)
  - **On-Device Offline AI Fallback:** Web Worker (`web/public/segmenter.worker.js` + `web/public/models/segformer_v7_fp16.onnx`) รันในเครื่อง 0 บาทเมื่อไม่มีเน็ต
  - **Database & Private Storage (Supabase):** Auth + Postgres (`profiles`, `meals`, `caregiver_links`) + Private Bucket `meal-photos` (`public = false`) ที่ล็อกด้วย RLS และโหลดภาพด้วย Signed URLs (`web/src/lib/use-media-url.ts`)
- **เป้าหมายที่ต้องทำบน MacBook (Phase 2.5 — ปรับเป็น Native SwiftUI แท้):**
  1. สร้างแอป **Native SwiftUI (`ios/KinWhyAI`)** ที่ใช้ **CoreBluetooth** แท้บน iOS (`BLECameraManager.swift` + `CRC32.swift`) โดยไม่ต้องพึ่ง Vercel `server.url` และ build ลง **iPhone 15** ผ่าน **Xcode 16.4 + Free Apple ID** (ฟรี \$0, ใบรับรองอายุ 7 วัน — ต้อง re-sign ช่วง 15–16 ธ.ค. ก่อน Pitch 17 ธ.ค.)
  2. พอร์ต Logic โภชนาการทั้งหมด (`NutritionEngine.swift` 3 Plate Profiles + Weighted Daily Balance + Caregiver Summary) และเชื่อมกับ Railway Cloud (`POST /api/analyze-image?source=ios`) + Supabase REST/Storage (`meal-photos` Private Bucket + Keychain session)
  3. สร้าง UI SwiftUI ครบ 3 แท็บ (`วันนี้`, `ประวัติ`, `ตั้งค่า`), หน้าผลวิเคราะห์ (`MealDetailView`), กล้อง iPhone / คลังภาพ, และการเชื่อมต่อกล้องห้อยคอ BLE
  4. สร้างเฟิร์มแวร์ **`hardware/esp32_s3_cam/kinwhy_cam_ble.ino`** (`NimBLE-Arduino`) โดย **คง `kinwhy_cam.ino` แบบ Wi-Fi เดิมไว้เป็น Backup**

---

## 2. Reading Order (ไฟล์ที่ต้องอ่านก่อนเริ่มลงมือ)

ให้อ่านไฟล์ต่อไปนี้ตามลำดับเพื่อให้เข้าใจสถาปัตยกรรม สัญญา BLE และจุดเชื่อมต่อโค้ดที่มีอยู่แล้ว 100%:

1. `docs/MACBOOK_IOS_HANDOFF.md` *(ไฟล์นี้)*
2. `docs/IMPLEMENTATION_PLAN.md` *(ดู **Section 0**, **Phase 2.5**, **Phase 4**, **Phase 5**)*
3. `docs/WEARABLE_BLE_ARCHITECTURE.md` *(ดูแนวคิด Companion-First BLE, Workflow Online/Offline และหลักการ Chunking)*
4. `docs/PROJECT_OVERVIEW.md` *(เข้าใจ Hybrid AI Mode, Privacy by Design และ 3 Plate Profiles)*
5. `web/package.json` *(ตรวจ dependencies ปัจจุบัน: Next `15.3.0`, React `19.1.0`, Tailwind v4)*
6. `web/src/components/meal-capture-context.tsx` *(จุดเชื่อมต่อหลัก: **`captureBlob(fileOrBlob: Blob): Promise<void>`**, `MealCaptureProvider`, toast `notify`)*
7. `web/src/app/settings/page.tsx` *(ดูการ์ดพับเก็บได้ `"กล้องห้อยคอ & ระบบขั้นสูง"` สำหรับวาง UI เชื่อมต่อ BLE และแถบ progress)*
8. `web/src/lib/supabase/config.ts` *(ตรวจวิธีอ่าน `NEXT_PUBLIC_SUPABASE_URL` และ Publishable/Anon Key)*
9. `hardware/esp32_s3_cam/kinwhy_cam.ino` *(นำ Camera Pinout, OPI PSRAM setup, Button/LED pins และการตั้งค่า VGA JPEG ไปใช้ต่อ — **ห้ามแก้ไขหรือลบไฟล์นี้**)*

---

## 3. Locked BLE GATT Contract (ต้องตรงกันทั้งฝั่ง ESP32-S3 และ `web/src/lib/ble.ts`)

ห้ามเปลี่ยน UUID หรือรูปแบบเฟรมข้อมูลต่อไปนี้โดยไม่แก้ทั้งสองฝั่งพร้อมกัน:

- **Device Advertised Name Prefix:** `KinWhy-Cam-` (เช่น `KinWhy-Cam-A1B2` จาก MAC / Chip ID 2 ไบต์ท้าย)
- **Primary Service (`KINWHY_SERVICE_UUID`):** `9a520001-7c3d-4e92-b1a0-8f4d2e6c0001`
- **Photo Stream Characteristic (`PHOTO_CHAR_UUID`, `NOTIFY`):** `9a520002-7c3d-4e92-b1a0-8f4d2e6c0001`
- **Control Characteristic (`CTRL_CHAR_UUID`, `WRITE | NOTIFY`):** `9a520003-7c3d-4e92-b1a0-8f4d2e6c0001`

### Packet Framing (`PHOTO_CHAR_UUID` Notify Chunks)

แต่ละ notification packet ประกอบด้วย **2-byte Header (`uint16_t` big-endian)** + Payload:

1. **Data Chunk Packet (`seq = 0x0000 .. 0xFFFE`):**
   - Bytes `[0..1]`: `uint16_t` big-endian sequence number (`0`, `1`, `2`, ...)
   - Bytes `[2..N]`: raw JPEG payload bytes (ขนาดสูงสุด `min(ATT_MTU - 5, maxChunk)`, ปกติ `~240–500 bytes` หลัง negotiate MTU บน NimBLE / CoreBluetooth)
2. **End-of-Frame (EOF) Packet (`seq = 0xFFFF`, ความยาวรวม `10 bytes`):**
   - Bytes `[0..1]`: `0xFF, 0xFF` (`0xFFFF`)
   - Bytes `[2..5]`: `uint32_t` big-endian — **Total JPEG byte length**
   - Bytes `[6..9]`: `uint32_t` big-endian — **IEEE 802.3 CRC32** ของไฟล์ JPEG ทั้งก้อน (`polynomial 0xEDB88320`)

> **การตรวจสอบฝั่งรับ (`web/src/lib/ble.ts`):**
> - เมื่อได้รับ chunk แรก (`seq === 0`) ให้เริ่ม buffer ใหม่และตรวจลำดับ `seq` ต่อเนื่อง (ห้ามกระโดด/ตกหล่น)
> - เมื่อได้รับแพ็กเก็ต `0xFFFF` ต้องตรวจให้ผ่านทั้ง 2 เงื่อนไขก่อนส่งเข้าโมเดล AI:
>   1. `receivedBytes.length === expectedTotalLength` (และตรวจ JPEG SOI `0xFF 0xD8` / EOI `0xFF 0xD9`)
>   2. `crc32(receivedBytes) === expectedCrc32`
> - หาก packet ขาดหรือ CRC32 ไม่ตรง ให้รีเซ็ต buffer และแจ้งสถานะ error (ไม่ส่งไฟล์เสียเข้า `captureBlob`)
> - *(Optional บน `CTRL_CHAR_UUID`)*: รองรับคำสั่ง ASCII สั้นๆ เช่น `CAP` (สั่งถ่ายภาพจากแอป) และแจ้งผลสั้นๆ กลับบอร์ดสำหรับไฟ LED

---

## 4. Exact Implementation Tasks (งานที่ต้องทำบน MacBook)

### Task 1: ติดตั้ง Capacitor และ BLE Plugin ใน `web/`
รันภายในโฟลเดอร์ `web/`:
```bash
cd web
npm install @capacitor/core @capacitor-community/bluetooth-le
npm install -D @capacitor/cli @capacitor/ios
```
> หมายเหตุ: `@capacitor/core` v6/v7 ให้เช็ค peer compatibility กับ `@capacitor-community/bluetooth-le` ให้เวอร์ชันตรงกัน

### Task 2: สร้าง `web/capacitor.config.ts`
- กำหนด `appId: "ai.kinwhy.app"`, `appName: "KinWhy AI"`
- ตั้ง `server.url` ชี้ไปที่ **Vercel Production URL** ของโปรเจกต์ (ตรวจสอบ URL จริงกับผู้ใช้ก่อน build เช่น `https://kinwhy-ai.vercel.app`, ตั้ง `cleartext: false`)
  - **ทำไมต้องใช้ `server.url` แทน `next export`:** เว็บ `web/` ใช้ Next.js App Router, dynamic route `/meal/[id]`, Supabase SSR middleware (`src/middleware.ts`) และ `/auth/callback` การชี้ `server.url` ทำให้ใช้งาน UI + Auth + Private Storage เดิมได้ 100% โดยไม่ต้องแก้ routing และอัปเดตตาม Vercel deploy ทันที
- เพิ่ม config สำหรับ `@capacitor-community/bluetooth-le`:
  ```ts
  plugins: {
    BluetoothLe: {
      displayStrings: {
        scanning: "กำลังค้นหากล้อง KinWhy AI...",
        cancel: "ยกเลิก",
        availableDevices: "อุปกรณ์ที่พบ",
        noDeviceFound: "ไม่พบกล้อง KinWhy-Cam ใกล้เคียง",
      },
    },
  }
  ```

### Task 3: สร้าง `web/src/lib/ble.ts` (Unified & SSR-Safe BLE Receiver)
- **ห้าม** import `@capacitor/core` หรือ `@capacitor-community/bluetooth-le` แบบที่ไปพังตอน Next.js SSR (`typeof window === "undefined"`) — ใช้ dynamic `import(...)` ภายในฟังก์ชันฝั่ง client เท่านั้น
- ตรวจแพลตฟอร์มอัตโนมัติ:
  - ถ้า `Capacitor.isNativePlatform()` -> ใช้ `@capacitor-community/bluetooth-le` (`BleClient.initialize()`, `requestDevice({ services: [KINWHY_SERVICE_UUID] })` หรือ namePrefix `KinWhy-Cam-`, `connect()`, `startNotifications(...)`)
  - ถ้าไม่ใช่ Native และมี `navigator.bluetooth` -> fallback ใช้ Web Bluetooth API สำหรับ Chrome (Windows / Android)
  - ถ้าไม่มีทั้งคู่ (เช่น iPhone Safari ปกติ) -> คืนข้อความแนะนำชัดเจนว่าให้เปิดผ่านแอป KinWhy AI บน iOS หรือ Android Chrome
- รองรับ callback สำหรับ:
  - สถานะการเชื่อมต่อ (`disconnected | scanning | connected | receiving`)
  - Progress การรับภาพ (`receivedBytes` / percent หรือ chunk count)
  - `onPhoto(jpegBlob)` เมื่อประกอบไฟล์และตรวจ CRC32 ผ่านสมบูรณ์
  - ฟังก์ชัน `disconnect()` (clean stopNotifications + disconnect)

### Task 4: เชื่อม BLE เข้า `MealCaptureContext` และ `SettingsPage`
1. **`web/src/components/meal-capture-context.tsx`:**
   - เก็บสถานะการเชื่อมต่อ BLE ไว้ใน `MealCaptureProvider` (จะได้ **ไม่หลุดเมื่อผู้ใช้เปลี่ยนหน้า** ระหว่าง `วันนี้` / `ประวัติ` / `มื้ออาหาร` / `ตั้งค่า`)
   - ปรับ `captureBlob(fileOrBlob: Blob, options?: { source?: "web" | "wearable" })` (ยังคง backward-compatible กับ call site เดิมที่ส่งแค่ `fileOrBlob`)
   - เมื่อ `ble.ts` ได้ `jpegBlob` จากกล้องห้อยคอ ให้เรียก `captureBlob(jpegBlob, { source: "wearable" })` พร้อมแสดง toast `notify("รับภาพจากกล้องห้อยคอแล้ว กำลังวิเคราะห์...")`
2. **`web/src/app/settings/page.tsx`:**
   - ในส่วน `"กล้องห้อยคอ & ระบบขั้นสูง"` (และพิจารณาแสดงสถานะสั้นๆ ในหน้า `/` ได้หากจำเป็นโดยไม่รกตา) ให้เพิ่มส่วน **เชื่อมต่อกล้องผ่าน Bluetooth (BLE)**:
     - ปุ่ม **"ค้นหาและเชื่อมกล้อง (BLE)"** / **"ตัดการเชื่อมต่อ"**
     - แสดงชื่ออุปกรณ์ที่เชื่อมอยู่, สถานะรับข้อมูล, และแถบ Progress เมื่อกำลังรับไฟล์ JPEG

### Task 5: สร้างโปรเจกต์ Xcode iOS & ตั้งสิทธิ์ Bluetooth
รันบน MacBook ภายในโฟลเดอร์ `web/`:
```bash
npx cap add ios
npx cap sync ios
```
- แก้ไข `web/ios/App/App/Info.plist` เพิ่มคีย์สิทธิ์ Bluetooth ให้ครบ:
  - `NSBluetoothAlwaysUsageDescription`: `"ใช้ Bluetooth เพื่อเชื่อมต่อและรับภาพอาหารจากกล้องห้อยคอ KinWhy AI"`
  - `NSBluetoothPeripheralUsageDescription`: `"ใช้ Bluetooth เพื่อเชื่อมต่อกับกล้องห้อยคอ KinWhy AI"`
- เปิด Xcode ด้วย `npx cap open ios`:
  - แถบ **Signing & Capabilities** -> เลือก **Team = Personal Team (Free Apple ID)** -> เปลี่ยน Bundle Identifier หากซ้ำ
  - เสียบสาย **iPhone 15** -> เลือก Target เป็น iPhone 15 -> กด **Run (▶)**
  - บน iPhone 15 เข้า `Settings -> General -> VPN & Device Management` แล้วกด **Trust** Apple Development profile ก่อนเปิดแอปครั้งแรก

### Task 6: สร้าง `hardware/esp32_s3_cam/kinwhy_cam_ble.ino`
- ใช้ `kinwhy_cam.ino` เป็นต้นแบบส่วน Camera GPIO (`BOARD_XIAO_ESP32S3_SENSE` / `BOARD_FREENOVE_ESP32S3_WROOM`), `FRAMESIZE_VGA`, `jpeg_quality = 12`, PSRAM check, ปุ่ม `PIN_BTN` และ `PIN_LED`
- ใช้ไลบรารี **`NimBLE-Arduino`** (Lightweight RAM สำหรับ ESP32-S3):
  - เปิดโฆษณา `KinWhy-Cam-XXXX` พร้อม `KINWHY_SERVICE_UUID`
  - ตั้ง `NimBLEDevice::setMTU(517)` (หรือ 247/512 ตามที่ negotiate ได้จริงกับ iOS) และคำนวณ payload ต่อก้อนจาก `mtu - 5`
  - เมื่อกดปุ่ม `PIN_BTN` (หรือรับคำสั่งจาก `CTRL_CHAR_UUID`): flush stale frame -> capture fresh `fb` -> คำนวณ IEEE 802.3 CRC32 -> ทยอยส่ง chunk `0x0000..` ผ่าน `PHOTO_CHAR_UUID->notify()` พร้อม pacing เล็กน้อยกัน BLE TX queue เต็ม (`delay(5–10)` หรือตรวจ notify status) -> ส่ง EOF `0xFFFF + len + crc32` -> คืน buffer `esp_camera_fb_return(fb)`
- อัปเดต `hardware/esp32_s3_cam/README.md` เพิ่มวิธีติดตั้งไลบรารี `NimBLE-Arduino` และวิธีเลือกแฟลชระหว่าง BLE (`kinwhy_cam_ble.ino`) กับ Wi-Fi Backup (`kinwhy_cam.ino`)

---

## 5. Critical Pitfalls & Guardrails (ข้อควรระวังสำคัญ)

1. **SSR & Linux Vercel Build Safety:**
   - Vercel รัน `next build` บน Linux (ไม่มี iOS native runtime) ดังนั้น **ทุกการ import `@capacitor/core` หรือ `@capacitor-community/bluetooth-le` ต้องปลอดภัยบน SSR/Node**
   - หลังแก้โค้ดใน `web/` ทุกครั้ง ต้องรันตรวจสอบทั้งคู่และให้ผ่าน 0 errors:
     ```bash
     npm --prefix web run typecheck
     npm --prefix web run build
     ```
2. **Google OAuth ใน iOS `WKWebView`:**
   - Google ปิดกั้นการล็อกอิน Google OAuth ภายใน Embedded `WKWebView` ของ Capacitor ด้วย error `403 disallowed_useragent`
   - **วิธีใช้งานที่ปลอดภัยช่วง Pitch (Phase 2.5):** ใช้ **Email/Password login บน Supabase** ซึ่ง `web/src/app/login/page.tsx` รองรับครบอยู่แล้ว (ทั้งสมัครและล็อกอิน) บน iPhone 15 แอป Capacitor ได้เลยทันที; ส่วน Native Google OAuth (`@capacitor/browser` + Universal/Deep Link) ยกไปทำให้สมบูรณ์ใน Phase 5 หรือทำเสริมหลัง BLE ทำงานจบแล้ว
3. **Secrets & Environment Variables:**
   - **ห้าม** commit `web/.env.local` หรือ key ที่มี `sb_secret_` เข้า Git เด็ดขาด (`web/src/lib/supabase/config.ts` ป้องกันไว้แล้ว)
   - ค่า `NEXT_PUBLIC_SUPABASE_URL` และ `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` ถูกฝังอยู่บน Vercel build ที่ `server.url` ชี้อยู่แล้ว
4. **ความสะอาดของ Git ตอน Push กลับให้เครื่อง Windows:**
   - **ห้าม** ลบหรือแก้ไฟล์ `hardware/esp32_s3_cam/kinwhy_cam.ino`
   - หาก commit `web/ios/` เข้า Git ให้ตรวจสอบว่า `.gitignore` ไม่ดึงไฟล์ขยะส่วนตัวของ Xcode เช่น `xcuserdata/`, `DerivedData/`, `.DS_Store` หรือไฟล์ `.p12`/provisioning ส่วนตัวเข้าไป (หากไม่ได้ต้องการแชร์ Xcode project หรืออยากให้เบา อาจตกลงกับผู้ใช้ก่อนว่า commit เฉพาะ `Info.plist` / config หรือทั้ง `web/ios/` แบบ clean)

---

## 6. Copy-Paste Starter Prompt สำหรับ AI บน MacBook

คัดลอกข้อความด้านล่างไปวางให้ AI บนเครื่อง MacBook หลังจาก `git pull` ล่าสุดแล้ว:

```text
คุณกำลังทำงานต่อในโปรเจกต์ KinWhy AI บน MacBook เพื่อทำ Phase 2.5: Capacitor iOS App (iPhone 15 + Xcode Free Apple ID) + ระบบรับภาพผ่าน Bluetooth LE จาก ESP32-S3-CAM

กรุณาอ่านไฟล์ต่อไปนี้ให้ครบก่อนเริ่มแก้ไขโค้ด:
1. docs/MACBOOK_IOS_HANDOFF.md
2. docs/IMPLEMENTATION_PLAN.md
3. docs/WEARABLE_BLE_ARCHITECTURE.md
4. web/package.json
5. web/src/components/meal-capture-context.tsx
6. web/src/app/settings/page.tsx
7. hardware/esp32_s3_cam/kinwhy_cam.ino

เงื่อนไขสำคัญ:
- ถามยืนยัน Vercel Production URL จริงของฉันก่อนตั้งค่า server.url ใน web/capacitor.config.ts
- ใช้ UUID และ BLE Packet Framing + CRC32 ตามที่ล็อกไว้ใน Section 3 ของ docs/MACBOOK_IOS_HANDOFF.md ทั้งใน web/src/lib/ble.ts และ hardware/esp32_s3_cam/kinwhy_cam_ble.ino
- ห้ามลบหรือแก้ hardware/esp32_s3_cam/kinwhy_cam.ino (เก็บไว้เป็น Wi-Fi Backup)
- ตรวจสอบว่า Capacitor/BLE imports ปลอดภัยต่อ Next.js SSR และรัน `npm --prefix web run typecheck && npm --prefix web run build` ให้ผ่านก่อนบอกให้ฉันทดสอบ Xcode Build ลง iPhone 15 และ push กลับ Git
```
