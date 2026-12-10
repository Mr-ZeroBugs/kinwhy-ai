"""Lightweight team web UI for reviewing & correcting SAM 2.1 food segmentation masks.

Usage:
    python training/label_studio.py
    python training/label_studio.py --port 8765 --out training/thai_labels_team.json
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import threading
from pathlib import Path
from typing import Any, Dict, List, Optional

import numpy as np
import uvicorn
from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse, HTMLResponse
from PIL import Image
from pydantic import BaseModel

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "datasets_cache"
WORK = CACHE / "thai_sam"
DEFAULT_OUT = ROOT / "training" / "thai_labels_team.json"
LAST_BATCH_FILE = ROOT / "training" / ".last_jev_batch.json"
LIST_FILES = ("list8.json", "list7.json", "list6.json", "list5.json", "list.json", "list2.json", "list3.json", "list4.json")
PRIOR_LABEL_FILES = (
    ROOT / "training" / "thai_labels.json",
    ROOT / "training" / "thai_labels_gemini.json",
)

CODE_OF: Dict[int, str] = {
    0: "b",
    1: "R",
    2: "S",
    3: "P",
    4: "E",
    5: "T",
    6: "V",
    7: "F",
    8: "M",
    9: "W",
    10: "L",
    255: "X",
}
VALID_CODES = {"b", "R", "S", "P", "E", "T", "V", "F", "M", "W", "L", "X"}


def normalize_code(code: str) -> str:
    c = str(code).strip()
    if c.upper() == "B":
        return "b"
    u = c.upper()
    if u in VALID_CODES:
        return u
    raise ValueError(f"Invalid class code: {code!r}")


def atomic_write_json(path: Path, data: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    text = json.dumps(data, ensure_ascii=False, indent=2)
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


def load_json_dict(path: Path) -> Dict[str, Any]:
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


class LabelPayload(BaseModel):
    overrides: Dict[str, str] = {}
    skip: bool = False


class StudioState:
    def __init__(self, work_dir: Path, out_path: Path, list_files: Optional[List[str]] = None) -> None:
        self.work_dir = work_dir
        self.out_path = out_path
        self.lock = threading.Lock()
        self.items: List[Dict[str, Any]] = []
        self.items_by_id: Dict[str, Dict[str, Any]] = {}

        files = list_files if list_files else [str(work_dir / fn) for fn in LIST_FILES]
        seen: set[str] = set()
        for fpath in files:
            p = Path(fpath)
            if not p.is_absolute():
                p = (work_dir / p) if (work_dir / p).exists() else (ROOT / p)
            if not p.exists():
                continue
            rows = json.loads(p.read_text(encoding="utf-8"))
            for it in rows:
                iid = str(it.get("id", ""))
                if not iid or iid in seen:
                    continue
                img_path = self._resolve_image_path(it)
                npz_path = work_dir / f"{iid}.npz"
                if not img_path.exists() or not npz_path.exists():
                    continue
                seen.add(iid)
                rec = dict(it)
                rec["_img_path"] = img_path
                rec["_npz_path"] = npz_path
                rec["_list_file"] = p.name
                self.items.append(rec)
                self.items_by_id[iid] = rec

        self.prior_labels: Dict[str, Any] = {}
        for lf in PRIOR_LABEL_FILES:
            if lf.resolve() != out_path.resolve():
                self.prior_labels.update(load_json_dict(lf))

        self.team_labels: Dict[str, Any] = load_json_dict(out_path)
        self._team_mtime_ns: int = self._current_out_mtime()

    def _current_out_mtime(self) -> int:
        try:
            return self.out_path.stat().st_mtime_ns
        except OSError:
            return 0

    def _reload_team_if_changed(self) -> None:
        mtime = self._current_out_mtime()
        if mtime != self._team_mtime_ns:
            self.team_labels = load_json_dict(self.out_path)
            self._team_mtime_ns = mtime

    def _resolve_image_path(self, it: Dict[str, Any]) -> Path:
        if "path" in it:
            p = self.work_dir / str(it["path"])
            if p.exists():
                return p
        return self.work_dir / f"{it['id']}.jpg"

    def _entry_for(self, iid: str) -> tuple[Optional[Dict[str, Any]], Optional[str]]:
        if iid in self.team_labels:
            val = self.team_labels[iid]
            return (val if isinstance(val, dict) else {}), "team"
        if iid in self.prior_labels:
            val = self.prior_labels[iid]
            return (val if isinstance(val, dict) else {}), "prior"
        return None, None

    def item_status(self, iid: str) -> tuple[str, Optional[str]]:
        entry, src = self._entry_for(iid)
        if entry is None:
            return "todo", None
        if entry.get("skip") is True:
            return "skipped", src
        return "done", src

    def list_summary(self) -> Dict[str, Any]:
        with self.lock:
            self._reload_team_if_changed()
            out_items = []
            counts = {"todo": 0, "done": 0, "skipped": 0}
            dishes: set[str] = set()
            for it in self.items:
                iid = it["id"]
                dish = str(it.get("dish") or "Unknown")
                dishes.add(dish)
                status, label_src = self.item_status(iid)
                counts[status] += 1
                out_items.append({
                    "id": iid,
                    "dish": dish,
                    "split": str(it.get("split") or ""),
                    "status": status,
                    "label_source": label_src,
                    "in_team": iid in self.team_labels,
                    "list_file": it["_list_file"],
                })
            last_batch_ids: List[str] = []
            if LAST_BATCH_FILE.exists():
                try:
                    raw_b = json.loads(LAST_BATCH_FILE.read_text(encoding="utf-8"))
                    if isinstance(raw_b, list):
                        last_batch_ids = [str(x) for x in raw_b]
                except Exception:
                    pass
            return {
                "total": len(out_items),
                "counts": counts,
                "dishes": sorted(dishes),
                "last_batch_ids": last_batch_ids,
                "out_file": str(self.out_path.relative_to(ROOT)) if self.out_path.is_relative_to(ROOT) else str(self.out_path),
                "items": out_items,
            }

    def get_item_data(self, iid: str) -> Dict[str, Any]:
        it = self.items_by_id.get(iid)
        if it is None:
            raise KeyError(iid)

        img_path: Path = it["_img_path"]
        npz_path: Path = it["_npz_path"]

        with Image.open(img_path) as im:
            orig_w, orig_h = im.size

        max_dim = 640
        scale = min(1.0, max_dim / max(orig_w, orig_h))
        disp_w = max(1, round(orig_w * scale))
        disp_h = max(1, round(orig_h * scale))

        with np.load(npz_path) as z:
            reg = z["reg"]
            prop_arr = z["prop"]

        reg_small = np.asarray(
            Image.fromarray(reg.astype(np.int32)).resize((disp_w, disp_h), Image.NEAREST),
            dtype=np.int32,
        )
        flat = reg_small.ravel()
        if flat.size == 0:
            rle: List[int] = []
        else:
            diff = np.flatnonzero(flat[1:] != flat[:-1]) + 1
            starts = np.concatenate(([0], diff))
            ends = np.concatenate((diff, [flat.size]))
            vals = flat[starts]
            lens = ends - starts
            rle_arr = np.empty(vals.size * 2, dtype=np.int32)
            rle_arr[0::2] = vals
            rle_arr[1::2] = lens
            rle = rle_arr.tolist()

        prop: Dict[str, str] = {}
        for row in prop_arr:
            rid = int(row[0])
            cid = int(row[1])
            prop[str(rid)] = CODE_OF.get(cid, "X")

        with self.lock:
            self._reload_team_if_changed()
            entry, label_src = self._entry_for(iid)
            status, _ = self.item_status(iid)

        overrides: Dict[str, str] = {}
        skipped = False
        if entry is not None:
            if entry.get("skip") is True:
                skipped = True
            else:
                # Apply optional map first if reading a prior entry that used map
                raw_map = entry.get("map")
                if isinstance(raw_map, dict):
                    for rid_str, pcode in prop.items():
                        if pcode in raw_map:
                            overrides[rid_str] = normalize_code(str(raw_map[pcode]))
                for k, v in entry.items():
                    if k.isdigit():
                        overrides[k] = normalize_code(str(v))

        return {
            "id": iid,
            "dish": str(it.get("dish") or "Unknown"),
            "split": str(it.get("split") or ""),
            "status": status,
            "label_source": label_src,
            "orig_width": orig_w,
            "orig_height": orig_h,
            "width": disp_w,
            "height": disp_h,
            "prop": prop,
            "overrides": overrides,
            "skipped": skipped,
            "rle": rle,
        }

    def save_label(self, iid: str, payload: LabelPayload) -> Dict[str, Any]:
        if iid not in self.items_by_id:
            raise KeyError(iid)

        if payload.skip:
            entry: Dict[str, Any] = {"skip": True}
            status = "skipped"
        else:
            clean: Dict[str, str] = {}
            for k, v in payload.overrides.items():
                if not str(k).isdigit():
                    continue
                clean[str(k)] = normalize_code(v)
            entry = clean
            status = "done"

        with self.lock:
            self._reload_team_if_changed()
            self.team_labels[iid] = entry
            atomic_write_json(self.out_path, self.team_labels)
            self._team_mtime_ns = self._current_out_mtime()

        return {"id": iid, "status": status, "entry": entry}


HTML_PAGE = r"""<!DOCTYPE html>
<html lang="th">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>KinWhy AI · SAM Label Studio</title>
<style>
  :root {
    --bg: #0b0d10;
    --panel: #151921;
    --panel-2: #1c222d;
    --border: rgba(255,255,255,0.10);
    --text: #f3f4f6;
    --muted: #9ca3af;
    --accent: #30d158;
    --danger: #ff453a;
    --warn: #ff9f0a;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    background: var(--bg);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Noto Sans Thai", sans-serif;
    display: flex;
    flex-direction: column;
    min-height: 100vh;
  }
  header {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 12px;
    padding: 10px 18px;
    background: var(--panel);
    border-bottom: 1px solid var(--border);
  }
  .brand { font-weight: 800; font-size: 16px; letter-spacing: -0.2px; display: flex; align-items: center; gap: 8px; }
  .brand-dot { width: 10px; height: 10px; border-radius: 50%; background: var(--accent); display: inline-block; }
  .progress-wrap {
    display: flex; align-items: center; gap: 8px;
    background: var(--panel-2); padding: 6px 12px; border-radius: 999px; border: 1px solid var(--border);
    font-size: 12px;
  }
  .progress-bar { width: 110px; height: 6px; background: rgba(255,255,255,0.1); border-radius: 999px; overflow: hidden; }
  .progress-fill { height: 100%; background: var(--accent); width: 0%; transition: width .2s ease; }
  select, button {
    background: var(--panel-2);
    color: var(--text);
    border: 1px solid var(--border);
    border-radius: 10px;
    padding: 7px 11px;
    font-size: 13px;
    cursor: pointer;
    font-family: inherit;
  }
  select:focus, button:focus { outline: 2px solid rgba(48,209,88,0.45); }
  button:hover { background: #252d3b; }
  button:disabled { opacity: 0.4; cursor: not-allowed; }
  .btn-primary { background: var(--accent); color: #052e12; font-weight: 700; border-color: transparent; }
  .btn-primary:hover { background: #3ee068; }
  .btn-danger { background: rgba(255,69,58,0.15); color: #ff6961; border-color: rgba(255,69,58,0.35); }
  .btn-danger:hover { background: rgba(255,69,58,0.28); }
  .spacer { flex: 1; }

  .meta-bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 10px;
    padding: 8px 18px;
    background: #101319;
    border-bottom: 1px solid var(--border);
    font-size: 13px;
  }
  .pill {
    padding: 3px 9px;
    border-radius: 999px;
    font-size: 11.5px;
    font-weight: 700;
    background: var(--panel-2);
    border: 1px solid var(--border);
  }
  .pill.todo { color: var(--warn); }
  .pill.done { color: var(--accent); }
  .pill.skipped { color: var(--danger); }
  .hover-info {
    margin-left: auto;
    color: #e5e7eb;
    font-variant-numeric: tabular-nums;
    background: var(--panel-2);
    padding: 4px 10px;
    border-radius: 8px;
    border: 1px solid var(--border);
    min-width: 240px;
    text-align: right;
  }

  main {
    flex: 1;
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 14px;
    padding: 14px 18px;
    align-items: start;
    max-width: 1480px;
    width: 100%;
    margin: 0 auto;
  }
  .pane {
    background: var(--panel);
    border: 1px solid var(--border);
    border-radius: 14px;
    padding: 10px;
    display: flex;
    flex-direction: column;
    gap: 8px;
  }
  .pane-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 12px;
    color: var(--muted);
    padding: 0 4px;
  }
  .stage {
    position: relative;
    width: 100%;
    display: flex;
    justify-content: center;
    align-items: center;
    background: #07090c;
    border-radius: 10px;
    overflow: hidden;
    min-height: 280px;
  }
  .stage img, .stage canvas {
    display: block;
    max-width: 100%;
    max-height: 58vh;
    width: auto;
    height: auto;
    user-select: none;
  }
  #segCanvas { cursor: crosshair; }

  .controls-bar {
    background: var(--panel);
    border-top: 1px solid var(--border);
    padding: 12px 18px 16px;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .palette {
    display: flex;
    flex-wrap: wrap;
    gap: 7px;
    justify-content: center;
  }
  .brush-btn {
    display: flex;
    align-items: center;
    gap: 7px;
    padding: 7px 11px;
    border-radius: 11px;
    border: 1.5px solid var(--border);
    background: var(--panel-2);
    color: var(--text);
    font-size: 12.5px;
    transition: transform .08s ease, border-color .1s ease, background .1s ease;
  }
  .brush-btn:hover { transform: translateY(-1px); }
  .brush-btn.active {
    border-color: #ffffff;
    background: #2b3446;
    box-shadow: 0 0 0 2px rgba(255,255,255,0.22);
  }
  .swatch {
    width: 13px;
    height: 13px;
    border-radius: 4px;
    border: 1px solid rgba(255,255,255,0.35);
    flex-shrink: 0;
  }
  .kbd {
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    font-size: 11px;
    font-weight: 800;
    background: rgba(255,255,255,0.12);
    padding: 1px 6px;
    border-radius: 5px;
  }
  .actions {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    max-width: 1440px;
    width: 100%;
    margin: 0 auto;
  }
  .action-group { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
  .toast {
    position: fixed;
    bottom: 20px;
    right: 20px;
    background: #1f2937;
    color: #fff;
    border: 1px solid rgba(255,255,255,0.18);
    padding: 10px 16px;
    border-radius: 12px;
    font-size: 13px;
    font-weight: 600;
    opacity: 0;
    pointer-events: none;
    transform: translateY(8px);
    transition: opacity .18s ease, transform .18s ease;
    z-index: 50;
  }
  .toast.show { opacity: 1; transform: translateY(0); }

  @media (max-width: 900px) {
    main { grid-template-columns: 1fr; }
    .hover-info { margin-left: 0; text-align: left; width: 100%; }
  }
</style>
</head>
<body>
<header>
  <div class="brand"><span class="brand-dot"></span>KinWhy SAM Label Studio</div>
  <div class="progress-wrap">
    <div class="progress-bar"><div class="progress-fill" id="progressFill"></div></div>
    <span id="progressText">0 / 0</span>
  </div>
  <select id="statusFilter" title="กรองตามสถานะ">
    <option value="todo">ยังไม่ตรวจ (Todo)</option>
    <option value="jev_latest">รอบ Jev ล่าสุด (0)</option>
    <option value="team">ที่ทีม / Jev ทำทั้งหมด</option>
    <option value="done">ตรวจแล้วทั้งหมด (Done)</option>
    <option value="skipped">ข้าม (Skipped)</option>
    <option value="all">ทั้งหมด (All)</option>
  </select>
  <select id="dishFilter" title="กรองตามเมนู">
    <option value="__all__">ทุกเมนู (All Dishes)</option>
  </select>
  <select id="itemSelect" title="เลือกรูปโดยตรง" style="max-width: 240px;"></select>
  <div class="spacer"></div>
  <span id="outFileBadge" style="font-size:11.5px; color:var(--muted);"></span>
</header>

<div class="meta-bar">
  <strong id="metaId" style="font-family:monospace; font-size:14px;">—</strong>
  <span id="metaDish" style="font-weight:700; color:#fff;">—</span>
  <span id="metaSplit" class="pill">—</span>
  <span id="metaStatus" class="pill todo">—</span>
  <span id="metaWarn" class="pill" style="display:none; color:#fbbf24; border-color:rgba(251,191,36,0.4);"></span>
  <div class="hover-info" id="hoverInfo">ชี้หรือคลิกที่ชิ้นอาหารด้านขวาเพื่อแก้หมวด</div>
</div>

<main>
  <section class="pane">
    <div class="pane-head">
      <span>ภาพต้นฉบับ (Original)</span>
      <span id="imgDimLabel">—</span>
    </div>
    <div class="stage">
      <img id="origImg" alt="Original food photo" />
    </div>
  </section>

  <section class="pane">
    <div class="pane-head">
      <span>ขอบ SAM 2.1 + คลิกเพื่อเปลี่ยนหมวด</span>
      <div style="display:flex; align-items:center; gap:10px;">
        <label style="display:flex; align-items:center; gap:5px; cursor:pointer;">
          <input type="checkbox" id="toggleLabels" checked /> แสดงป้ายตัวอักษร (N)
        </label>
        <label style="display:flex; align-items:center; gap:5px;">
          ความทึบสี <input type="range" id="opacitySlider" min="0" max="100" value="55" style="width:80px; padding:0;" />
        </label>
      </div>
    </div>
    <div class="stage">
      <canvas id="segCanvas"></canvas>
    </div>
  </section>
</main>

<section class="controls-bar">
  <div class="palette" id="palette"></div>
  <div class="actions">
    <div class="action-group">
      <button id="prevBtn" title="ลูกศรซ้าย">← ก่อนหน้า</button>
      <button id="nextBtn" title="ลูกศรขวา (ไม่บันทึก)">ถัดไป →</button>
      <button id="undoBtn" title="ปุ่ม Z">↶ Undo (Z)</button>
      <button id="resetBtn" title="คืนค่าที่โมเดลเดาไว้ตอนแรก">↺ รีเซ็ตเป็นค่าเริ่มต้น</button>
    </div>
    <div class="action-group">
      <button id="skipBtn" class="btn-danger" title="รูปเสีย / ไม่ใช่อาหาร / collage">⊘ ข้ามรูปเสีย (Skip)</button>
      <button id="saveNextBtn" class="btn-primary" title="ปุ่ม Space หรือ Enter">✓ บันทึก & รูปถัดไป (Space)</button>
    </div>
  </div>
</section>

<div class="toast" id="toast"></div>

<script>
const BRUSHES = [
  { code: "R", key: "R", name: "ข้าว / โจ๊ก", desc: "ข้าวสวย ข้าวเหนียว ข้าวต้ม โจ๊ก", rgb: [245, 245, 220] },
  { code: "S", key: "S", name: "เส้น / แป้ง / มัน", desc: "ก๋วยเตี๋ยว วุ้นเส้น ขนมปัง มันฝรั่ง", rgb: [230, 170, 60] },
  { code: "P", key: "P", name: "เนื้อสัตว์ / ทะเล", desc: "หมู ไก่ หมูสับ ปลา กุ้ง หมึก ลูกชิ้น", rgb: [200, 50, 50] },
  { code: "E", key: "E", name: "ไข่", desc: "ไข่เจียว ไข่ดาว ไข่ต้ม ไข่ตุ๋น ไข่พะโล้", rgb: [255, 220, 0] },
  { code: "T", key: "T", name: "เต้าหู้ / ถั่ว", desc: "เต้าหู้ ถั่วลิสง เม็ดมะม่วง", rgb: [150, 100, 200] },
  { code: "V", key: "V", name: "ผัก / สมุนไพร", desc: "ผัก เห็ด พริก กระเทียม มะละกอ", rgb: [40, 170, 60] },
  { code: "F", key: "F", name: "ผลไม้ / มะนาว", desc: "ผลไม้ มะม่วง มะนาวซีก", rgb: [255, 120, 180] },
  { code: "W", key: "W", name: "ขนมหวาน", desc: "ของหวาน เค้ก ทับทิมกรอบ", rgb: [255, 0, 255] },
  { code: "L", key: "L", name: "น้ำซุป / น้ำแกง", desc: "น้ำซุป น้ำแกงกะทิ น้ำราด เครื่องดื่ม", rgb: [60, 140, 230] },
  { code: "b", key: "B", name: "พื้นหลัง / จาน", desc: "จาน ชาม โต๊ะ ช้อนส้อม มือ", rgb: [45, 45, 50] },
  { code: "X", key: "X", name: "ไม่แน่ใจ / น้ำจิ้ม", desc: "ดูไม่ออก ถ้วยน้ำจิ้ม ซอสคลุก", rgb: [128, 128, 128] },
];

const CODE_RGB = { M: [120, 80, 40] };
const CODE_NAME = { M: "อาหารคลุก (ควรแก้เป็น R/S/P/V/E)" };
BRUSHES.forEach(b => {
  CODE_RGB[b.code] = b.rgb;
  CODE_NAME[b.code] = b.name;
});

let allItems = [];
let filteredItems = [];
let lastBatchIds = [];
let currentItem = null;
let currentReg = null;
let currentProp = {};
let currentCodes = {};
let undoStack = [];
let activeBrush = "P";
let hoverRid = 0;
let baseImg = new Image();
let overlayAlpha = 0.55;
let showLabels = true;
let regionCenters = {};
let edgeMask = null;

const origImg = document.getElementById("origImg");
const canvas = document.getElementById("segCanvas");
const ctx = canvas.getContext("2d");

function showToast(msg) {
  const el = document.getElementById("toast");
  el.textContent = msg;
  el.classList.add("show");
  clearTimeout(showToast._t);
  showToast._t = setTimeout(() => el.classList.remove("show"), 1900);
}

function renderPalette() {
  const wrap = document.getElementById("palette");
  wrap.innerHTML = "";
  for (const b of BRUSHES) {
    const btn = document.createElement("button");
    btn.className = "brush-btn" + (activeBrush === b.code ? " active" : "");
    btn.title = `${b.name}: ${b.desc}`;
    btn.innerHTML = `<span class="swatch" style="background:rgb(${b.rgb.join(",")})"></span><span class="kbd">${b.key}</span><span>${b.name}</span>`;
    btn.onclick = () => { activeBrush = b.code; renderPalette(); };
    wrap.appendChild(btn);
  }
}

async function fetchItems(preserveId = null) {
  const res = await fetch("/api/items");
  const data = await res.json();
  allItems = data.items;
  lastBatchIds = data.last_batch_ids || [];

  const latestOpt = document.querySelector('#statusFilter option[value="jev_latest"]');
  if (latestOpt) latestOpt.textContent = `รอบ Jev ล่าสุด (${lastBatchIds.length})`;

  const doneCount = data.counts.done + data.counts.skipped;
  const pct = data.total ? Math.round((doneCount / data.total) * 100) : 0;
  document.getElementById("progressFill").style.width = pct + "%";
  document.getElementById("progressText").textContent = `${doneCount} / ${data.total} (${pct}%)`;
  document.getElementById("outFileBadge").textContent = `บันทึกไปที่: ${data.out_file}`;

  const dishSel = document.getElementById("dishFilter");
  const prevDish = dishSel.value || "__all__";
  const dishTodoCounts = {};
  const dishTotalCounts = {};
  for (const it of allItems) {
    dishTotalCounts[it.dish] = (dishTotalCounts[it.dish] || 0) + 1;
    if (it.status === "todo") dishTodoCounts[it.dish] = (dishTodoCounts[it.dish] || 0) + 1;
  }
  dishSel.innerHTML = `<option value="__all__">ทุกเมนู (${allItems.length})</option>`;
  for (const d of data.dishes) {
    const opt = document.createElement("option");
    opt.value = d;
    const td = dishTodoCounts[d] || 0;
    opt.textContent = `${d} (เหลือ ${td}/${dishTotalCounts[d] || 0})`;
    dishSel.appendChild(opt);
  }
  dishSel.value = [...dishSel.options].some(o => o.value === prevDish) ? prevDish : "__all__";

  applyFilters(preserveId);
}

function applyFilters(targetId = null) {
  const st = document.getElementById("statusFilter").value;
  const dish = document.getElementById("dishFilter").value;
  const latestSet = new Set(lastBatchIds);
  if (st === "jev_latest") {
    const byId = new Map(allItems.map(it => [it.id, it]));
    filteredItems = lastBatchIds.map(id => byId.get(id)).filter(it => it && (dish === "__all__" || it.dish === dish));
  } else {
    filteredItems = allItems.filter(it => {
      if (st === "team") {
        if (!it.in_team) return false;
      } else if (st !== "all" && it.status !== st) {
        return false;
      }
      if (dish !== "__all__" && it.dish !== dish) return false;
      return true;
    });
  }

  const sel = document.getElementById("itemSelect");
  sel.innerHTML = "";
  filteredItems.forEach((it, idx) => {
    const opt = document.createElement("option");
    opt.value = it.id;
    const mark = it.status === "done" ? "✓" : (it.status === "skipped" ? "⊘" : "•");
    opt.textContent = `${idx + 1}. ${mark} ${it.id} (${it.dish})`;
    sel.appendChild(opt);
  });

  if (filteredItems.length === 0) {
    currentItem = null;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    origImg.removeAttribute("src");
    document.getElementById("metaId").textContent = "ไม่มีรูปในตัวกรองนี้";
    document.getElementById("metaDish").textContent = "ลองเปลี่ยนตัวกรองด้านบน";
    document.getElementById("metaSplit").textContent = "—";
    document.getElementById("metaStatus").textContent = "—";
    return;
  }

  let pick = targetId && filteredItems.some(i => i.id === targetId)
    ? targetId
    : filteredItems[0].id;
  sel.value = pick;
  loadItem(pick);
}

async function loadItem(id) {
  const res = await fetch(`/api/item/${encodeURIComponent(id)}`);
  if (!res.ok) {
    showToast("โหลดรูปไม่สำเร็จ");
    return;
  }
  const data = await res.json();
  currentItem = data;
  currentProp = data.prop || {};
  currentCodes = { ...currentProp, ...(data.overrides || {}) };
  undoStack = [];
  hoverRid = 0;

  document.getElementById("itemSelect").value = id;
  document.getElementById("metaId").textContent = data.id;
  document.getElementById("metaDish").textContent = data.dish;
  document.getElementById("metaSplit").textContent = data.split || "—";
  const stEl = document.getElementById("metaStatus");
  stEl.textContent = data.status === "done" ? `ตรวจแล้ว (${data.label_source || "team"})` : (data.status === "skipped" ? "ข้ามไว้ (Skipped)" : "ยังไม่ตรวจ");
  stEl.className = "pill " + data.status;
  document.getElementById("imgDimLabel").textContent = `${data.orig_width}×${data.orig_height}`;

  const w = data.width, h = data.height;
  const reg = new Int32Array(w * h);
  let pos = 0;
  const rle = data.rle;
  for (let i = 0; i < rle.length; i += 2) {
    const v = rle[i], c = rle[i + 1];
    reg.fill(v, pos, pos + c);
    pos += c;
  }
  currentReg = reg;
  precomputeGeometry(reg, w, h);
  updateWarnBadge();

  const imgUrl = `/api/image/${encodeURIComponent(id)}`;
  origImg.src = imgUrl;
  baseImg = new Image();
  baseImg.onload = () => {
    canvas.width = w;
    canvas.height = h;
    drawCanvas();
  };
  baseImg.src = imgUrl;
}

function precomputeGeometry(reg, w, h) {
  // Precompute crisp white border mask and widest-span interior point per region
  edgeMask = new Uint8Array(w * h);
  const bestSpan = {};
  for (let y = 0; y < h; y++) {
    const rowOff = y * w;
    let runRid = reg[rowOff];
    let runStart = 0;
    for (let x = 0; x < w; x++) {
      const idx = rowOff + x;
      const r = reg[idx];
      if ((x > 0 && reg[idx - 1] !== r) || (y > 0 && reg[idx - w] !== r)) {
        edgeMask[idx] = 1;
      }
      if (r !== runRid) {
        if (runRid > 0) {
          const span = x - runStart;
          if (!bestSpan[runRid] || span > bestSpan[runRid].span) {
            bestSpan[runRid] = { span, x: Math.floor((runStart + x) / 2), y };
          }
        }
        runRid = r;
        runStart = x;
      }
    }
    if (runRid > 0) {
      const span = w - runStart;
      if (!bestSpan[runRid] || span > bestSpan[runRid].span) {
        bestSpan[runRid] = { span, x: Math.floor((runStart + w) / 2), y };
      }
    }
  }
  regionCenters = bestSpan;
}

function updateWarnBadge() {
  const mCount = Object.values(currentCodes).filter(c => c === "M").length;
  const el = document.getElementById("metaWarn");
  if (mCount > 0) {
    el.style.display = "inline-block";
    el.textContent = `มี ${mCount} ชิ้นที่เป็น M (ควรแก้เป็น R/S/P/V/E)`;
  } else {
    el.style.display = "none";
  }
}

function drawCanvas() {
  if (!currentItem || !currentReg || !baseImg.complete) return;
  const w = currentItem.width, h = currentItem.height;
  ctx.clearRect(0, 0, w, h);
  ctx.drawImage(baseImg, 0, 0, w, h);

  const imgData = ctx.getImageData(0, 0, w, h);
  const px = imgData.data;
  const a = overlayAlpha;
  const invA = 1 - a;

  for (let i = 0; i < currentReg.length; i++) {
    const rid = currentReg[i];
    if (edgeMask && edgeMask[i]) {
      const p = i * 4;
      if (rid === hoverRid && hoverRid > 0) {
        px[p] = 255; px[p + 1] = 255; px[p + 2] = 0;
      } else {
        px[p] = 255; px[p + 1] = 255; px[p + 2] = 255;
      }
      continue;
    }
    if (rid === 0) continue;
    const code = currentCodes[String(rid)] || "X";
    const rgb = CODE_RGB[code] || [128, 128, 128];
    const localA = (rid === hoverRid) ? Math.min(0.85, a + 0.25) : a;
    const localInv = 1 - localA;
    const p = i * 4;
    px[p]     = (px[p]     * localInv + rgb[0] * localA) | 0;
    px[p + 1] = (px[p + 1] * localInv + rgb[1] * localA) | 0;
    px[p + 2] = (px[p + 2] * localInv + rgb[2] * localA) | 0;
  }
  ctx.putImageData(imgData, 0, 0);

  if (showLabels) {
    ctx.font = "bold 11px ui-monospace, Menlo, monospace";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    for (const [ridStr, pos] of Object.entries(regionCenters)) {
      if (pos.span < 10) continue;
      const code = currentCodes[ridStr] || "X";
      const txt = `${ridStr}${code}`;
      const tw = ctx.measureText(txt).width + 6;
      const bx = Math.min(Math.max(pos.x, tw / 2 + 2), w - tw / 2 - 2);
      const by = Math.min(Math.max(pos.y, 9), h - 9);
      ctx.fillStyle = Number(ridStr) === hoverRid ? "rgba(255,215,0,0.95)" : "rgba(0,0,0,0.75)";
      ctx.fillRect(bx - tw / 2, by - 8, tw, 16);
      ctx.fillStyle = Number(ridStr) === hoverRid ? "#000000" : "#fde047";
      ctx.fillText(txt, bx, by);
    }
  }
}

function canvasCoords(e) {
  const rect = canvas.getBoundingClientRect();
  const x = Math.floor(((e.clientX - rect.left) / rect.width) * canvas.width);
  const y = Math.floor(((e.clientY - rect.top) / rect.height) * canvas.height);
  return [
    Math.max(0, Math.min(canvas.width - 1, x)),
    Math.max(0, Math.min(canvas.height - 1, y)),
  ];
}

canvas.addEventListener("mousemove", e => {
  if (!currentReg || !currentItem) return;
  const [x, y] = canvasCoords(e);
  const rid = currentReg[y * currentItem.width + x];
  if (rid !== hoverRid) {
    hoverRid = rid;
    drawCanvas();
  }
  const infoEl = document.getElementById("hoverInfo");
  if (rid > 0) {
    const code = currentCodes[String(rid)] || "X";
    const propCode = currentProp[String(rid)] || "X";
    const changed = code !== propCode ? ` (เดิม ${propCode})` : "";
    infoEl.textContent = `ชิ้น #${rid} · ${code}: ${CODE_NAME[code] || code}${changed}`;
  } else {
    infoEl.textContent = "ขอบภาพ / นอกบริเวณชิ้นอาหาร";
  }
});

canvas.addEventListener("mouseleave", () => {
  if (hoverRid !== 0) {
    hoverRid = 0;
    drawCanvas();
  }
});

canvas.addEventListener("click", e => {
  if (!currentReg || !currentItem) return;
  const [x, y] = canvasCoords(e);
  const rid = currentReg[y * currentItem.width + x];
  if (rid <= 0) return;
  const key = String(rid);
  const prev = currentCodes[key] || "X";
  if (prev === activeBrush) return;
  undoStack.push({ key, prev });
  currentCodes[key] = activeBrush;
  updateWarnBadge();
  drawCanvas();
});

function undoLast() {
  if (!undoStack.length) return;
  const last = undoStack.pop();
  currentCodes[last.key] = last.prev;
  updateWarnBadge();
  drawCanvas();
}

function resetToProposal() {
  if (!currentItem) return;
  currentCodes = { ...currentProp };
  undoStack = [];
  updateWarnBadge();
  drawCanvas();
  showToast("คืนค่าที่โมเดลเดาไว้เริ่มต้นแล้ว");
}

function findNextId(afterId) {
  const idx = filteredItems.findIndex(it => it.id === afterId);
  if (idx >= 0 && idx + 1 < filteredItems.length) return filteredItems[idx + 1].id;
  if (idx > 0) return filteredItems[idx - 1].id;
  return null;
}

async function saveCurrent(skip = false) {
  if (!currentItem) return;
  const id = currentItem.id;
  const overrides = {};
  if (!skip) {
    for (const [rid, code] of Object.entries(currentCodes)) {
      if (currentProp[rid] !== code) {
        overrides[rid] = code;
      }
    }
  }
  const nextCandidate = findNextId(id);
  const res = await fetch(`/api/label/${encodeURIComponent(id)}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ overrides, skip }),
  });
  if (!res.ok) {
    showToast("บันทึกไม่สำเร็จ!");
    return;
  }
  showToast(skip ? `ข้ามรูป ${id} แล้ว` : `บันทึก ${id} แล้ว (${Object.keys(overrides).length} จุดแก้)`);
  await fetchItems(nextCandidate);
}

function moveRelative(delta) {
  if (!currentItem || !filteredItems.length) return;
  const idx = filteredItems.findIndex(it => it.id === currentItem.id);
  const nextIdx = Math.max(0, Math.min(filteredItems.length - 1, idx + delta));
  if (nextIdx !== idx) loadItem(filteredItems[nextIdx].id);
}

document.getElementById("statusFilter").addEventListener("change", () => applyFilters());
document.getElementById("dishFilter").addEventListener("change", () => applyFilters());
document.getElementById("itemSelect").addEventListener("change", e => loadItem(e.target.value));
document.getElementById("opacitySlider").addEventListener("input", e => {
  overlayAlpha = Number(e.target.value) / 100;
  drawCanvas();
});
document.getElementById("toggleLabels").addEventListener("change", e => {
  showLabels = e.target.checked;
  drawCanvas();
});
document.getElementById("prevBtn").onclick = () => moveRelative(-1);
document.getElementById("nextBtn").onclick = () => moveRelative(1);
document.getElementById("undoBtn").onclick = undoLast;
document.getElementById("resetBtn").onclick = resetToProposal;
document.getElementById("skipBtn").onclick = () => saveCurrent(true);
document.getElementById("saveNextBtn").onclick = () => saveCurrent(false);

document.addEventListener("keydown", e => {
  const tag = (e.target && e.target.tagName) ? e.target.tagName.toUpperCase() : "";
  if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA") return;

  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "z") {
    e.preventDefault();
    undoLast();
    return;
  }
  const k = e.key.toUpperCase();
  if (k === "Z") { e.preventDefault(); undoLast(); return; }
  if (k === "N") {
    e.preventDefault();
    showLabels = !showLabels;
    document.getElementById("toggleLabels").checked = showLabels;
    drawCanvas();
    return;
  }
  if (e.key === " " || e.key === "Enter") {
    e.preventDefault();
    saveCurrent(false);
    return;
  }
  if (e.key === "ArrowLeft") { e.preventDefault(); moveRelative(-1); return; }
  if (e.key === "ArrowRight") { e.preventDefault(); moveRelative(1); return; }

  const match = BRUSHES.find(b => b.key === k);
  if (match) {
    activeBrush = match.code;
    renderPalette();
  }
});

renderPalette();
fetchItems();
</script>
</body>
</html>
"""


def create_app(state: StudioState) -> FastAPI:
    app = FastAPI(title="KinWhy SAM Label Studio")

    @app.get("/", response_class=HTMLResponse)
    def index() -> str:
        return HTML_PAGE

    @app.get("/api/items")
    def api_items() -> Dict[str, Any]:
        return state.list_summary()

    @app.get("/api/item/{item_id}")
    def api_item(item_id: str) -> Dict[str, Any]:
        try:
            return state.get_item_data(item_id)
        except KeyError:
            raise HTTPException(status_code=404, detail="Item not found")

    @app.get("/api/image/{item_id}")
    def api_image(item_id: str):
        it = state.items_by_id.get(item_id)
        if it is None:
            raise HTTPException(status_code=404, detail="Image not found")
        return FileResponse(it["_img_path"], media_type="image/jpeg")

    @app.post("/api/label/{item_id}")
    def api_save(item_id: str, payload: LabelPayload) -> Dict[str, Any]:
        try:
            return state.save_label(item_id, payload)
        except KeyError:
            raise HTTPException(status_code=404, detail="Item not found")
        except ValueError as exc:
            raise HTTPException(status_code=400, detail=str(exc))

    return app


def main() -> None:
    parser = argparse.ArgumentParser(description="KinWhy SAM 2.1 Team Label Studio")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--out", default=str(DEFAULT_OUT))
    parser.add_argument("--list", nargs="*", default=None, help="Optional list*.json files")
    args = parser.parse_args()

    out_path = Path(args.out)
    if not out_path.is_absolute():
        out_path = ROOT / out_path

    state = StudioState(WORK, out_path, args.list)
    print(f"Loaded {len(state.items)} SAM items from {WORK}", flush=True)
    print(f"Saving team labels to {out_path}", flush=True)
    print(f"Open http://localhost:{args.port}", flush=True)

    app = create_app(state)
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
