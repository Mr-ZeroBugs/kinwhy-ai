# KinWhy AI — Implementation Plan (5 ธ.ค. – 17 ธ.ค. 2026)

แผนปฏิบัติการสำหรับเตรียมระบบ **KinWhy AI** ให้พร้อมสมบูรณ์สำหรับการ Pitch วันที่ **17 ธันวาคม 2026** (ระยะเวลา 12 วัน) โดยโฟกัสเฉพาะสิ่งที่สร้างผลกระทบสูงสุดต่อความสำเร็จของเดโมและเรื่องเล่าทางธุรกิจ พร้อมแยกงานที่ไม่จำเป็นต่อการ Pitch ออกไปหลังวันที่ 17

---

## 0. ขอบเขตงานและสิ่งที่ "พักไว้หลัง Pitch"

### ทำก่อนวันที่ 17 ธ.ค.
1. เชื่อมต่อ **ESP32-S3-CAM ↔ Cloud Server ↔ Web App** แบบ Real-Time End-to-End (ใช้งานได้จริงโดยไม่ต้องเปิดโน้ตบุ๊กบนเวที)
2. เพิ่มฟีเจอร์หลักบนหน้าเว็บให้ตรงกับ Pitch Deck: **3 Plate Profiles**, **Daily Cumulative Balance**, **คำแนะนำมื้อถัดไป**, และ **Caregiver Summary**
3. Deploy เว็บพร้อมโมเดลล่าสุด **`SegFormer-B2 v7_fp16`** (`55.7 MB`, Thai Daily 2:1:1 median error **2.63 pp**)
4. *(เสริมแบบ Low-Risk)* อัปเกรดโมเดลสู่ **`v8`** ด้วยข้อมูลอาหารไทยประจำวันเพิ่ม + Knowledge Distillation บน Vast.ai

### สิ่งที่ "พักไว้ก่อน" จนพ้นวันที่ 17 ธ.ค.
- **แอป Native iOS / Android (`mobile/` Expo):** Web PWA ใน `public/` ติดตั้งบนหน้าจอโฮมและใช้งานเต็มจอได้ทั้ง iOS/Android อยู่แล้ว การแก้ build/store ช่วงโค้งสุดท้ายกินเวลาสูงโดยไม่เพิ่มคะแนน Pitch
- **การส่งภาพผ่าน Bluetooth (BLE Image Chunking):** ใช้ Wi-Fi (`Hotspot มือถือ 2.4GHz`) สำหรับเดโมบนเวทีเพื่อให้เสถียรและเร็วที่สุด ส่วน BLE + Wi-Fi Direct วางอยู่ใน Technical Roadmap รุ่น Production
- **การเปิดใช้ VLM (`backend/vlm.py`) ใน Production:** คงโมเดล Segmentation บนเครื่อง/Cloud เป็นแกนหลักเพื่อชูจุดขาย **0 บาท/รูป และ Privacy**

---

## Phase 1 (6 ธ.ค.) — Pre-Flight Browser Check + เชื่อม ESP32-S3-CAM ↔ Cloud ↔ Web

### เป้าหมาย
1. ยืนยันตั้งแต่เช้าวันที่ 6 ธ.ค. ว่า `segformer_v7_fp16.onnx` รันบน iPhone Safari จริงได้ลื่น (ถ้าไม่ผ่านจะได้สลับ fallback ทัน)
2. กดปุ่มถ่ายภาพที่ตัวกล้องห้อยคอ ESP32-S3-CAM → ภาพส่งขึ้น Cloud → รัน `SegFormer-B2 v7` (ขนาน Decision Layer) → ไฟ LED ที่อุปกรณ์แจ้งผล + รูปและผลวิเคราะห์ 2:1:1 เด้งขึ้นหน้าเว็บใน **~1–2 วินาที**

### งานที่ต้องทำ
0. **Pre-Flight Check บนมือถือจริง (เช้า 6 ธ.ค. — ก่อนเริ่ม Phase 2):**
   - เปิดทดสอบโหลดและรัน `public/models/segformer_v7_fp16.onnx` บน **iPhone Safari จริง** ทันที เพื่อตรวจปัญหา WASM FP16 operator fallback ช้าหรือกิน RAM จนแท็บเด้ง
   - **Fallback Plan:** หาก Safari ช้าหรือเด้ง ให้ใช้ `training/export_onnx.py` ส่งออก **`v7_int8_static_qdq`** (`~30.3 MB`, `~372 ms`) เป็นโมเดลเว็บแทนทันที
1. **Backend & Parallel Decision Layer (`backend/app.py`, `backend/decision.py`):**
   - เพิ่ม query/form flag `compact=1` ใน `POST /api/analyze-image`: ตอบกลับเฉพาะ JSON ขนาดเล็ก (`is_food`, `meal_type`, `plate.plate_211.score`, `plate.plate_211.ratio`, `advice`) โดยตัด `overlay_png_b64` ออก เพื่อไม่ให้ RAM ของ ESP32-S3 เต็ม
   - **Hardened SSE (`GET /api/device/stream` + `GET /api/device/latest`):**
     - ล็อก Uvicorn เป็น **`--workers 1`** เท่านั้น เพื่อให้ broadcast queue ใน RAM แชร์กันระหว่าง request จาก ESP32 และหน้าเว็บที่เปิดฟัง SSE
     - ส่ง **SSE Heartbeat** (`: ping\n\n`) ทุก **15–20 วินาที** เพื่อป้องกัน Reverse Proxy ของ Cloud ตัดการเชื่อมต่อช่วงยืนพูดสไลด์
     - เปิด **CORS** ให้ตรง Origin ของเว็บ (`https://kinwhy-ai.vercel.app`) และเก็บผลล่าสุดไว้ใน **RAM Cache ชั่วคราว 60 วินาที** (replay ทันทีเมื่อ SSE reconnect) กันพลาดหากเผลอ refresh หน้าจอบนเวที
   - **Parallel Vision Decision Layer (`backend/decision.py` — เฉพาะตอน Online/Cloud):**
     - ออกแบบแบบ Provider-Agnostic (`classify_meal(jpeg_bytes, timeout=1.2)`) รองรับ **Jev (Typesafe AI)** *(หากรองรับ Vision)* หรือ **Gemini 2.5 Flash-Lite**
     - รันขนานกับ `SegFormer-B2` ด้วย `asyncio.gather` พร้อมตั้งเพดาน **`timeout=1.2s`** เพื่อทำ **OOD Food Guard** (กันโต๊ะไม้/จานเปล่า/มือคน) และแยกบริบท **`main_meal` (weight 1.0) vs `snack` (weight 0.35)** โดยแทบไม่เพิ่ม Latency รวม (`max(SegFormer, Decision)`)
     - **Graceful Degradation:** หากไม่มีเน็ตหรือ API เกิน `1.2s` ระบบตัดเข้า Fallback ใช้ผลจาก `SegFormer` + กฎปกติทันที
2. **Frontend (`public/app.js`):**
   - เพิ่มปุ่ม/โหมด **"เชื่อมกล้องห้อยคอ (Live)"** ในหน้าหลัก
   - เชื่อมต่อ `EventSource('<CLOUD_URL>/api/device/stream')` เมื่อมีอีเวนต์ใหม่เข้ามา ให้แสดงผลมื้อนั้นทันทีและบันทึกลง IndexedDB (`public/lib/store.js`) อัตโนมัติ
3. **Cloud Deployment:**
   - ใช้ [Dockerfile](../Dockerfile) ที่มีอยู่แล้ว Deploy `backend/` ขึ้นแพลตฟอร์ม:
     - **ตัวเลือกหลักสำหรับวัน Pitch (\$5/เดือน):** **Railway Hobby (Always-On)** — ไม่หลับ ไม่ติด proxy timeout และไม่มี cold start ระหว่างรอคิวขึ้นเวที
     - **ตัวเลือก Dev / Backup ฟรี (\$0):** **Hugging Face Spaces (Docker)** — `2 vCPU / 16 GB RAM` + HTTPS URL ฟรี (เหมาะให้เพื่อนใช้เทสต์ระหว่างพัฒนา)
   - ใช้โมเดล `models/segformer_v7_fp32.onnx` (หรือ `public/models/segformer_v7_fp16.onnx` ขนาด `55.7 MB` ซึ่งอยู่ใน Git repo แล้ว และได้ความแม่นเท่า `fp32` ภายใน 0.01 pp)
4. **Hardware (`ESP32-S3-CAM` Arduino Firmware):**
   - ตั้ง Wi-Fi ต่อเข้า **Mobile Hotspot 2.4 GHz** (ถ้าใช้ iPhone ต้องเปิด *Maximize Compatibility*)
   - เปิด **OPI PSRAM** ใน Arduino IDE (`Tools → PSRAM → OPI PSRAM`) สำหรับ TLS/HTTPS buffer
   - ตั้งค่ากล้อง `PIXFORMAT_JPEG`, `FRAMESIZE_VGA` (`640×480`) หรือ `SVGA` (`800×600`), `jpeg_quality = 12` (ขนาดไฟล์ ~30–60 KB)
   - ใช้ `WiFiClientSecure` (`client.setInsecure()`) ส่ง `HTTPS POST` แบบ `multipart/form-data` (chunk stream 4 KB ตรงจาก camera framebuffer) ไปที่ `/api/analyze-image?compact=1`
   - Parse JSON ที่ได้กลับมาสั่งไฟ LED / Buzzer: `is_food=false` → แดง, `score>=70` → เขียว, `score<70` → เหลือง/ส้ม

### การตรวจสอบ (Verification)
- ทดสอบเปิดเว็บจริงบน iPhone Safari แล้วประมวลผลภาพอาหาร 3–5 ภาพต่อเนื่อง (ตรวจความเร็วและอาการ crash)
- ยิงจำลองด้วย `curl -X POST -F "image=@meal.jpg" "https://<CLOUD_URL>/api/analyze-image?compact=1"` แล้วทิ้งหน้าเว็บโหมด Live ไว้ > 90 วินาทีเพื่อตรวจว่า SSE Heartbeat เลี้ยงสายไม่หลุด และลอง refresh หน้าจอเพื่อตรวจ 60s RAM cache replay
- ทดสอบกับบอร์ด ESP32-S3-CAM จริงผ่าน Hotspot มือถือ 10 ครั้งต่อเนื่อง วัด Latency และความเสถียร

---

## Phase 2 (7–8 ธ.ค.) — อัปเกรด Web Features ให้ตรง Pitch Deck

### เป้าหมาย
เปลี่ยนจาก "ตัวสาธิตตัดเกรด 2:1:1 รายมื้อ" ให้เป็นโปรดักต์ที่สะท้อน Core Thesis ของ Pitch Deck อย่างสมบูรณ์ (**Weighted Daily Cumulative Balance + 3 Plate Profiles + Caregiver Loop**)

### งานที่ต้องทำ
1. **อัปเดต Logic โภชนาการทั้ง JS และ Python (`public/lib/plate.js` & `backend/nutrition.py`):**
   - รองรับ **3 Evidence-Based Plate Profiles**:
     - `standard` — **2 : 1 : 1** (`50% ผัก : 25% แป้ง : 25% โปรตีน`) — คนทั่วไป, ผู้ป่วยเบาหวาน/ก่อนเบาหวาน, ผู้สูงอายุ *(กรมอนามัย / สสส., ADA Diabetes Plate Method 2025, Harvard Healthy Eating Plate, Tufts MyPlate for Older Adults)*
     - `active` — **1.5 : 1.5 : 1** (`37.5% ผัก : 37.5% แป้ง : 25% โปรตีน`) — คนออกกำลังกายประจำ / ใช้แรงเยอะ *(USOPC & UCCS Athlete's Plate®)*
     - `endurance` — **1 : 2 : 1** (`25% ผัก : 50% แป้ง : 25% โปรตีน`) — นักกีฬาวันซ้อมหนัก/วันแข่ง *(USOPC & UCCS Athlete's Plate® Hard Day)*
   - เพิ่มฟังก์ชันคำนวณ **Weighted Daily Cumulative Balance (งบดุลสะสมรายวันแบบถ่วงน้ำหนัก):**
     - กำหนดน้ำหนักมื้ออาหาร: **`มื้อหลัก (Main Meal) = 1.0`** / **`มื้อเล็ก-ของว่าง (Snack) = 0.35`** เพื่อไม่ให้ของว่างชิ้นเล็ก (เช่น ไข่ต้ม 1 ฟอง = โปรตีน 100%) ไปดึงค่าเฉลี่ยทั้งวันเท่ากับอาหารมื้อใหญ่
     - ในโหมด Online/Cloud ใช้ค่าเริ่มต้น `main_meal` / `snack` จาก Decision Layer และในทุกโหมด (รวมถึง **Offline 100%**) ผู้ใช้กดสลับได้ใน **1 แตะ**
   - เพิ่ม **Next-Meal Recommendation:** คำนวณส่วนที่ยังขาดหรือเกินจากมื้อที่ผ่านมา แล้วแนะนำสิ่งที่ควรเติมในมื้อถัดไป (เช่น *"มื้อกลางวันแป้งเกินเป้า ลองเพิ่มผักอีก 1 ทัพพีในมื้อเย็นเพื่อให้สมดุลตลอดวัน"*)
2. **อัปเกรด UI (`public/app.js`, `public/styles.css`):**
   - ตัวเลือกสลับ Plate Profile บนหน้าแรก + ป้ายอ้างอิงแหล่งแพทย์
   - ปุ่มเลือกขนาดมื้อแบบ 1 แตะ (**มื้อหลัก / ของว่าง**) ในหน้าผลของมื้อ + การ์ด **งบดุลสะสมรายวัน (Daily Balance)** ในหน้า `วันนี้` พร้อมคำแนะนำมื้อถัดไป
   - ปุ่ม **"สรุปผลส่งผู้ดูแล / แพทย์ (Caregiver Summary)"** กดคัดลอกสรุปสัดส่วนทั้งวันเป็นข้อความภาษาไทยพร้อมส่งเข้า LINE ให้ลูกหลานหรือนักโภชนาการได้ทันที
3. **Deploy Web (`public/`):**
   - ตรวจสอบ `public/models/model.json` ว่าชี้ไปที่โมเดลที่ผ่าน iPhone Safari check (`segformer_v7_fp16.onnx` หรือ `int8_static_qdq` fallback)
   - Deploy ขึ้น Vercel (`npx vercel deploy --prod`) และทดสอบเปิดบนเบราว์เซอร์จริง (Desktop + iOS Safari + Android Chrome)

### การตรวจสอบ (Verification)
- รัน `python -m pytest -v tests/test_nutrition.py tests/test_plate_js.py` — ผลคำนวณระหว่าง Python และ JavaScript (ทั้ง 3 โปรไฟล์ และ Weighted Daily Balance) ต้องตรงกัน 100%
- ทดสอบบนเบราว์เซอร์จริงทั้งโหมด Online และ Offline (ปิดเน็ตในมือถือแล้วลองถ่าย/อัปโหลด + สลับ `มื้อหลัก / ของว่าง` + เปลี่ยน Plate Profile)

---

## Phase 3 (9–13 ธ.ค.) — ดันความแม่นโมเดลสู่ `v8` *(Optional / Low-Risk เพราะ `v7` พร้อม Pitch แล้ว)*

### เป้าหมาย
ลด Error เฉพาะเมนูที่กลุ่ม **ผู้สูงอายุ/ผู้ป่วย NCDs** กินบ่อยแต่ยังมีข้อมูล SAM น้อย (`Joke`, `KaiThoon`, `EggsStewed`, `TomKhaGai`, `MassamanGai`, `PadThai`, `FriedKale`) รวมถึงภาพถ่ายจากมือถือ/กล้องจริง

### งานที่ต้องทำ
1. **เก็บข้อมูล & ทำ SAM Label เพิ่ม 100–150 ภาพ (9–10 ธ.ค.):**
   - ใช้ `training/sam_label.py` ทำ label ภาพจาก `THFOOD-50` ในเมนูที่ยังอ่อน (ปัจจุบัน `KaiThoon`, `EggsStewed`, `TomKhaGai`, `KuayJab`, `Suki` มีในชุดเทรนเพียงเมนูละ 3–4 ภาพ)
   - ถ่ายภาพอาหารไทยจริงจากกล้องมือถือและกล้องห้อยคอ 50–100 ภาพ (สภาพแสงร้านข้าวแกง/บ้านจริง) แล้วทำ SAM mask ด้วยวิธีเดียวกัน
2. **เทรนบน Vast.ai GPU (11–12 ธ.ค., งบประมาณ ~\$3–\$5):**
   - เช่า RTX 4090 (`~$0.40/ชม.`)
   - เทรน **Teacher ตัวใหญ่ (`SegFormer-B4` หรือ `SegFormer-B5`)** ด้วยข้อมูลชุดใหม่
   - ใช้ Teacher ตัวใหญ่ re-pseudo-label `THFOOD-50` + ทำ **Knowledge Distillation (`B4/B5 → SegFormer-B2`)**
   - Export เป็น `segformer_v8_fp16.onnx` (ขนาดยังคง ~55 MB เท่าเดิม) และ `segformer_v8_fp32.onnx`
3. **Promotion Gate (13 ธ.ค.):**
   - วัดผลเทียบ `v7_fp16` บน `thai_daily_test`, `thai_test`, `foodcal_test`, `foodseg103_val`, `nonfood_tiny_imagenet`
   - **ใช้กฎเดิม:** สลับ `model.json` และ Cloud เป็น `v8` **เฉพาะเมื่อ** `v8` ชนะ `v7` ชัดเจนบน `thai_daily_test` และไม่ถดถอยบน `foodseg103_val` / `nonfood`

---

## Phase 4 (14–16 ธ.ค.) — Freeze Code, ซ้อมเดโมจริง & เตรียมความพร้อมวัน Pitch

1. **14 ธ.ค. — Code Freeze:** หยุดแก้โค้ดหลักและโมเดล ล็อกเวอร์ชันที่จะใช้บนเวที
2. **15 ธ.ค. — Full Dress Rehearsal:**
   - ซ้อมโฟลว์จริง: เปิด Hotspot มือถือ 2.4GHz → กดถ่ายที่ ESP32-S3-CAM → ขึ้น Cloud → เด้งเข้าหน้าจอพรีเซนต์
   - อัด **คลิปวิดีโอเดโมการใช้งานจริง (Fallback Video)** เผื่อกรณีสถานที่จัดงานมีสัญญาณมือถืออับหรือฮาร์ดแวร์ขัดข้องฉุกเฉิน
3. **16 ธ.ค. — Pitch & Q&A Final Check:**
   - เตรียมตัวเลขหลักขึ้นสไลด์: `v7_fp16` **55.7 MB**, รันบนเครื่อง **0 บาท/รูป**, Food Gate **100%**, Thai Daily 2:1:1 median error **2.63 pp**
   - ซ้อมตอบคำถามกรรมการ: *Honest Precision vs Calorie Apps*, *Privacy & On-Device*, *ESP32-S3 Retention Rationale*, *Daily Cumulative Balance + 3 Medical Plate Profiles*, *Unit Economics*
