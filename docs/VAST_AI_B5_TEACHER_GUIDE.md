# Vast.ai Guide: Train SegFormer-B5 (640×640) 10-Class Teacher

คู่มือรันเทรน Teacher **`SegFormer-B5 (640×640)`** บน Vast.ai ด้วย dataset `compiled_v8_train.parquet` (`20,428` rows, `4,124` รูปไทยคลีน) เพื่อเอากลับมา Distill ลงโมเดลมือถือ `SegFormer-B2` / `B1` บนเครื่องที่บ้าน

---

## 1. สเปกเครื่อง Vast.ai ที่แนะนำ
- **GPU:** `1x RTX 4090` (`24 GB VRAM`) — ราคาประมาณ `~$0.30–$0.50/ชม.`
- **Image/Template:** `PyTorch` (CUDA 12.x + Python 3.10+)
- **Disk:** `>= 30 GB`
- **เวลาที่คาด:** ~45–60 นาที (`10 epochs`) → ค่าเช่าประมาณ **`< $1` (~35 บาท)**

---

## 2. Clone โค้ดบนเครื่อง Vast.ai
เปิด SSH เข้า Vast.ai แล้วรัน:
```bash
git clone https://github.com/Mr-ZeroBugs/kinwhy-ai.git
cd kinwhy-ai
mkdir -p datasets_cache models
```

---

## 3. อัปโหลด Dataset จากเครื่อง Windows (`~1.87 GB`)
เปิด PowerShell บนเครื่อง Windows ที่โฟลเดอร์ repo แล้วแทน `<PORT>` กับ `<HOST>` ตามที่ Vast.ai ให้มา (เช่น `-P 12345 root@1.2.3.4`):

```powershell
scp -P <PORT> `
  datasets_cache/compiled_v8_train.parquet `
  datasets_cache/thai_sam_val.parquet `
  datasets_cache/foodseg103_val.parquet `
  datasets_cache/tiny_imagenet_val.parquet `
  datasets_cache/tiny_nonfood_ids.json `
  datasets_cache/thai_sam_test.parquet `
  datasets_cache/foodcal_test.parquet `
  datasets_cache/uecfoodpix_val.parquet `
  root@<HOST>:~/kinwhy-ai/datasets_cache/
```

*(หมายเหตุ: 5 ไฟล์แรกจำเป็นสำหรับเทรน, 3 ไฟล์หลัง `thai_sam_test`, `foodcal_test`, `uecfoodpix_val` เอาไว้วัด benchmark ครบทุกชุดทันทีหลังเทรนจบ)*

---

## 4. รันเทรนใน `tmux` (กันหลุดเวลา SSH ดับ)
บนเครื่อง Vast.ai:
```bash
cd ~/kinwhy-ai
tmux new -s train_b5
bash training/vast_run_b5.sh
```
- ถ้าจะถอดหน้าจอออกโดยให้เทรนวิ่งต่อ: กด `Ctrl+b` แล้วตามด้วย `d`
- กลับเข้ามาดู log เดิม: `tmux attach -t train_b5`
- สคริปต์จะปรับ `BATCH_SIZE` ตาม VRAM ให้อัตโนมัติ (`RTX 4090 24 GB` → `8×2`, `10 epochs`), โหลด `nvidia/segformer-b5-finetuned-ade-640-640`, เทรนใน `BF16`, และวัดผลทั้ง `best` กับ `last_ema` ให้ครบ

---

## 5. ดาวน์โหลด Teacher & ผลวัดกลับเครื่อง Windows แล้วปิดเครื่อง
เมื่อเทรน + eval จบ (`Saved final EMA checkpoint` และพิมพ์ผล eval ครบ):
รันคำสั่งนี้ใน PowerShell บนเครื่อง Windows เพื่อดูด checkpoint (`~338 MB/ไฟล์`) + log + ผล eval กลับเข้า `models/`:

```powershell
scp -P <PORT> `
  "root@<HOST>:~/kinwhy-ai/models/segformer_b5_v8_teacher*.pt" `
  "root@<HOST>:~/kinwhy-ai/models/segformer_b5_v8_teacher_history.json" `
  "root@<HOST>:~/kinwhy-ai/models/eval_b5_v8_teacher*.json" `
  "root@<HOST>:~/kinwhy-ai/models/train_b5_v8_teacher.log" `
  models/
```

เช็กว่าไฟล์ลงใน `models/` ครบแล้ว **กด Destroy instance บน Vast.ai ทันที** เพื่อหยุดคิดค่าเช่าครับ!

---

## 6. ขั้นต่อไปหลังได้ไฟล์กลับมา
ส่ง `models/segformer_b5_v8_teacher.pt` (หรือ `_last_ema.pt` ตัวที่คะแนนดีกว่า) มาให้ agent เพื่อสร้าง precomputed soft teacher logits หรือ Knowledge Distillation (`B5 → B2`/`B1`) บน RTX 4060 ที่บ้านต่อได้ฟรี 0 บาทเลยครับ
