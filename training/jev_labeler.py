"""Automated Jev (TypeSafe System One) reviewer/labeler for SAM 2.1 food regions.

Acts as Jev's "arms and legs":
  1. Sends a side-by-side image (original | white SAM borders) to check if the photo & SAM cuts are usable;
     if not, records `{"skip": true}` automatically.
  2. For each SAM region, sends a side-by-side image (original | dimmed image with true-color region + yellow border)
     asking Jev both `clean_cut` (noul) and `class_code` (choice: R/S/P/E/T/V/F/W/L/b/X).
  3. Writes decisions atomically to `training/thai_labels_team.json` (compatible with `sam_label.py` & `label_studio.py`).

Usage:
    $env:TYPESAFE_API_KEY="ts_..."
    python -u training/jev_labeler.py --benchmark 5
    python -u training/jev_labeler.py --list datasets_cache/thai_sam/list5.json --limit 3
    python -u training/jev_labeler.py --list datasets_cache/thai_sam/list5.json
"""

from __future__ import annotations

import argparse
import base64
import concurrent.futures
import io
import json
import os
import sys
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "datasets_cache"
WORK = CACHE / "thai_sam"
DEFAULT_LIST = WORK / "list5.json"
DEFAULT_OUT = ROOT / "training" / "thai_labels_team.json"
LAST_BATCH_FILE = ROOT / "training" / ".last_jev_batch.json"

sys.path.insert(0, str(ROOT / "training"))
import sam_label as S  # noqa: E402

VALID_CHOICES = {"R", "S", "P", "E", "T", "V", "F", "W", "L", "b", "X"}

STRICT_SOUP_DISHES = {
    "TomKhaGai",
    "TomYumKung",
    "GaengJued",
    "GaengKeawWan",
    "BitterMelonSoup",
    "TomSaab",
    "TomJued",
}

CLASS_CRITERIA: Dict[str, str] = {
    "R": "Steamed rice, sticky rice, fried rice grains, or porridge/congee rice (ข้าวสวย ข้าวเหนียว โจ๊ก).",
    "S": "Noodles, vermicelli, glass noodles, bread, pasta, potato, taro, corn, crispy dough (เส้นก๋วยเตี๋ยว วุ้นเส้น ขนมปัง มันฝรั่ง).",
    "P": "Animal protein: pork, minced pork, chicken, duck, beef, fish, shrimp, squid, crab, clams/cockles, meatballs, sausage, seafood (เนื้อสัตว์ หมู ไก่ เป็ด ปลา กุ้ง หมึก ปู หอย).",
    "E": "Eggs: fried egg, boiled/stewed egg, omelette, steamed egg custard, salted egg, son-in-law egg (ไข่ดาว ไข่เจียว ไข่ต้ม ไข่ตุ๋น ไข่พะโล้).",
    "T": "Plant protein: tofu, tempeh, beans, peanuts, cashews (เต้าหู้ ถั่ว).",
    "V": "Solid vegetables, leafy greens, herbs, mushrooms, chilies, cucumber, cabbage, green papaya, garlic (ผัก เห็ด พริก สมุนไพร; NOT green curry liquid).",
    "F": "Fruit or lime/lemon wedges (ผลไม้ มะนาวซีก).",
    "W": "Desserts, cakes, sweet toppings, Thai sweets (ขนมหวาน).",
    "L": "Distinct visible pools of liquid broth, soup, coconut/green curry liquid, gravy, beverages (น้ำซุป น้ำแกง น้ำกะทิ; NOT white ceramic bowl rims/interiors, shadows, or thin stir-fry oil glaze on plates).",
    "b": "Background: empty plate, white ceramic bowl rim/interior, table, cutlery, chopsticks, cloth, hands (จาน ชาม ขอบชาม โต๊ะ ช้อนส้อม).",
    "X": "Uncertain: dipping sauce cup, smeared oily sauce, shadow/glare, blurry/unidentifiable, or mixed inseparable foods.",
}


def load_env_if_needed() -> None:
    if os.environ.get("TYPESAFE_API_KEY"):
        return
    for candidate in (ROOT / ".env", ROOT / "backend" / ".env"):
        if not candidate.exists():
            continue
        for line in candidate.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k in ("TYPESAFE_API_KEY", "TYPESAFE_API_URL", "DECISION_MODEL") and k not in os.environ and v:
                os.environ[k] = v


def normalize_choice(raw: str) -> str:
    s = str(raw).strip()
    if s.lower() == "b":
        return "b"
    u = s.upper()
    return u if u in VALID_CHOICES else "X"


def panel_dimensions(orig_w: int, orig_h: int) -> Tuple[int, int]:
    """Return (pw, ph) with ph >= 288 so TypeSafe minimum side requirement (288px) is always satisfied."""
    ph = max(288, min(384, round(orig_h * (384.0 / max(orig_w, orig_h)))))
    pw = max(144, round(orig_w * (ph / orig_h)))
    return pw, ph


def encode_jpeg_b64(im: Image.Image, quality: int = 80) -> str:
    buf = io.BytesIO()
    im.save(buf, format="JPEG", quality=quality)
    return base64.b64encode(buf.getvalue()).decode("ascii")


def render_clean_photo(im: Image.Image) -> Image.Image:
    """Single clean photo scaled so min side >= 288 for TypeSafe."""
    pw, ph = panel_dimensions(im.width, im.height)
    if pw < 288:
        scale = 288.0 / pw
        pw = 288
        ph = max(288, round(ph * scale))
    return im.resize((pw, ph), Image.BILINEAR)


def render_region_image(im: Image.Image, reg: np.ndarray, rid: int) -> Image.Image:
    """Side-by-side: original context | dimmed photo with region `rid` in 100% true color + yellow border."""
    pw, ph = panel_dimensions(im.width, im.height)
    left = im.resize((pw, ph), Image.BILINEAR)
    regs = np.asarray(Image.fromarray(reg.astype(np.int32)).resize((pw, ph), Image.NEAREST))

    arr = np.asarray(left, dtype=np.float32)
    sel = regs == rid
    dimmed = (arr * 0.30).astype(np.uint8)
    right_arr = np.where(sel[..., None], arr.astype(np.uint8), dimmed)

    # 2px-ish bright yellow contour around selected region so tiny/bright pieces stand out clearly
    border = np.zeros((ph, pw), dtype=bool)
    border[1:, :] |= sel[1:, :] != sel[:-1, :]
    border[:-1, :] |= sel[:-1, :] != sel[1:, :]
    border[:, 1:] |= sel[:, 1:] != sel[:, :-1]
    border[:, :-1] |= sel[:, :-1] != sel[:, 1:]
    right_arr[border] = (255, 230, 0)

    canvas = Image.new("RGB", (pw * 2 + 8, ph), (20, 20, 20))
    canvas.paste(left, (0, 0))
    canvas.paste(Image.fromarray(right_arr), (pw + 8, 0))
    return canvas


def call_typesafe(image_b64: str, questions: Dict[str, Any], timeout: float = 20.0, retries: int = 3) -> Dict[str, Any]:
    url = os.environ.get("TYPESAFE_API_URL", "https://api.typesafe.ai/v1/systemone").strip()
    key = os.environ.get("TYPESAFE_API_KEY", "").strip()
    if not key:
        raise RuntimeError("TYPESAFE_API_KEY is not set. Set $env:TYPESAFE_API_KEY first.")
    model = os.environ.get("DECISION_MODEL", "jev-latest").strip() or "jev-latest"

    body = {
        "model": model,
        "state": {"photo": "sam-panel"},
        "assets": {
            "sam-panel": {"type": "image", "format": "jpeg", "data_base64": image_b64},
        },
        "questions": questions,
    }
    payload = json.dumps(body).encode("utf-8")

    last_err: Optional[Exception] = None
    for attempt in range(retries + 1):
        try:
            req = urllib.request.Request(
                url,
                data=payload,
                headers={
                    "Content-Type": "application/json",
                    "Authorization": f"Bearer {key}",
                    "TypeSafe-Danger-Zone-Images": "true",
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            return data.get("answers", {})
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(min(8.0, 1.0 * (2 ** attempt)))
    raise RuntimeError(f"TypeSafe request failed after {retries + 1} attempts: {last_err}")


def check_image_usable(im: Image.Image, dish: str, threshold: float) -> Tuple[bool, float]:
    clean_im = render_clean_photo(im)
    b64 = encode_jpeg_b64(clean_im, quality=80)
    questions = {
        "usable": {
            "type": "noul",
            "instructions": (
                f"Does this photo show one clear, real dish of food ('{dish}') where ingredients are visible "
                "(answer NO only if it is a multi-photo collage, text/ad graphic, completely blurred, or non-food)?"
            ),
        }
    }
    ans = call_typesafe(b64, questions)
    prob = float(ans.get("usable", {}).get("noul", 1.0))
    return prob >= threshold, prob


def classify_region(
    im: Image.Image,
    reg: np.ndarray,
    rid: int,
    dish: str,
    clean_threshold: float,
) -> Tuple[int, str, float]:
    reg_im = render_region_image(im, reg, rid)
    b64 = encode_jpeg_b64(reg_im, quality=80)
    questions = {
        "clean_cut": {
            "type": "noul",
            "instructions": (
                f"Left shows full context (dish '{dish}'). Right dims everything except ONE bright region inside the yellow border. "
                "Answer YES if this region mostly belongs to one category (minor edge bleed is completely fine). "
                "Answer NO only if SAM badly failed and merged large portions of food with the bowl/plate or two totally unrelated groups."
            ),
        },
        "class_code": {
            "type": "choice",
            "instructions": (
                f"Looking at the bright highlighted region inside the yellow border on the right (context '{dish}' on the left), "
                "which label best describes the main visible content inside that region?"
            ),
            "criteria": CLASS_CRITERIA,
        },
    }
    ans = call_typesafe(b64, questions)
    clean_prob = float(ans.get("clean_cut", {}).get("noul", 1.0))
    raw_choice = str(ans.get("class_code", {}).get("choice", "X"))
    code = "X" if clean_prob < clean_threshold else normalize_choice(raw_choice)
    return rid, code, clean_prob


def is_confident_outer_bg(
    mask: np.ndarray,
    prop_cid: int,
    mean_conf: float,
    iid: str,
    area_frac: float,
    perim: int,
    only_uncertain: bool = True,
) -> bool:
    """Return True when a `prop==0` region is clearly outer table/plate background (never interior soup/food)."""
    if prop_cid != 0:
        return False
    if only_uncertain and area_frac < 0.02 and mean_conf >= 0.90:
        return True
    edges = int(mask[0, :].any()) + int(mask[-1, :].any()) + int(mask[:, 0].any()) + int(mask[:, -1].any())
    bfrac = (
        int(mask[0, :].sum()) + int(mask[-1, :].sum()) + int(mask[:, 0].sum()) + int(mask[:, -1].sum())
    ) / max(perim, 1)
    if edges >= 3 or bfrac >= 0.25:
        return True
    if mean_conf >= 0.65 and bfrac >= 0.15:
        return True
    return mean_conf >= 0.85 and iid.startswith("fc_")


def label_single_item(
    it: Dict[str, Any],
    workers: int,
    usable_thresh: float,
    clean_thresh: float,
    only_uncertain: bool,
) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    iid = it["id"]
    dish = str(it.get("dish") or "ThaiDish")
    im = Image.open(WORK / f"{iid}.jpg").convert("RGB")
    with np.load(WORK / f"{iid}.npz") as z:
        reg = z["reg"]
        v3conf = z["v3conf"].astype(np.float32)
        prop = {int(k): int(v) for k, v in z["prop"]}

    usable, usable_prob = check_image_usable(im, dish, usable_thresh)
    if not usable:
        return {"skip": True}, {"id": iid, "dish": dish, "skipped": True, "reason": "photo_gate", "usable_prob": round(usable_prob, 3), "calls": 1}

    tot_px = max(reg.size, 1)
    h_img, w_img = reg.shape
    perim = max(2 * (h_img + w_img), 1)
    target_rids: List[int] = []
    for rid, prop_cid in sorted(prop.items()):
        mask = reg == rid
        if not mask.any():
            continue
        area_frac = float(np.count_nonzero(mask)) / tot_px
        mean_conf = float(v3conf[mask].mean())
        if is_confident_outer_bg(mask, prop_cid, mean_conf, iid, area_frac, perim, only_uncertain=only_uncertain):
            continue
        target_rids.append(rid)

    predicted: Dict[int, str] = {rid: S.CODE_OF.get(cid, "X") for rid, cid in prop.items()}
    calls = 1
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
        futs = [pool.submit(classify_region, im, reg, rid, dish, clean_thresh) for rid in target_rids]
        for fut in concurrent.futures.as_completed(futs):
            rid, code, _ = fut.result()
            predicted[rid] = code
            calls += 1

    # Post-region SAM quality check:
    # 1) Too much of the food area rejected as X or <2% valid food.
    # 2) Fragmented soup/broth: SAM only cut tiny liquid specks without capturing the main broth pool.
    valid_food_px = 0
    x_px = 0
    l_areas: List[float] = []
    for rid, code in predicted.items():
        cnt = int(np.count_nonzero(reg == rid))
        if code == "X":
            x_px += cnt
        elif code != "b":
            valid_food_px += cnt
            if code == "L":
                l_areas.append(cnt / tot_px)
    valid_food_frac = valid_food_px / tot_px
    x_frac = x_px / tot_px
    max_l_frac = max(l_areas) if l_areas else 0.0
    total_l_frac = sum(l_areas)

    if valid_food_frac < 0.02 or (x_frac > 0.25 and x_frac > valid_food_frac):
        return {"skip": True}, {
            "id": iid,
            "dish": dish,
            "skipped": True,
            "reason": f"bad_sam(food={valid_food_frac:.2f},X={x_frac:.2f})",
            "usable_prob": round(usable_prob, 3),
            "calls": calls,
        }
    if (dish in STRICT_SOUP_DISHES and max_l_frac < 0.025) or (
        len(l_areas) >= 2 and max_l_frac < 0.015 and total_l_frac < 0.03
    ):
        return {"skip": True}, {
            "id": iid,
            "dish": dish,
            "skipped": True,
            "reason": f"bad_sam_soup(maxL={max_l_frac:.3f},totL={total_l_frac:.3f},nL={len(l_areas)})",
            "usable_prob": round(usable_prob, 3),
            "calls": calls,
        }

    overrides: Dict[str, str] = {}
    for rid, code in sorted(predicted.items()):
        prop_code = S.CODE_OF.get(prop[rid], "X")
        if code != prop_code:
            overrides[str(rid)] = code

    stats = {
        "id": iid,
        "dish": dish,
        "skipped": False,
        "usable_prob": round(usable_prob, 3),
        "regions": len(prop),
        "checked": len(target_rids),
        "overrides": len(overrides),
        "calls": calls,
    }
    return overrides, stats


def atomic_write_json(path: Path, data: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    payload = json.dumps(data, ensure_ascii=False, indent=2)
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(payload)
        f.flush()
        os.fsync(f.fileno())
    for attempt in range(15):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            if attempt == 14:
                raise
            time.sleep(0.05 * (attempt + 1))


def run_benchmark(n: int, workers: int, usable_thresh: float, clean_thresh: float, only_uncertain: bool) -> None:
    list_path = WORK / "list.json"
    human_path = ROOT / "training" / "thai_labels.json"
    items = json.loads(list_path.read_text(encoding="utf-8"))
    human = json.loads(human_path.read_text(encoding="utf-8"))

    picked = [it for it in items if it["id"] in human and not human[it["id"]].get("skip") and (WORK / f"{it['id']}.npz").exists()][:n]
    if not picked:
        print("No human-labeled items found for benchmark.", flush=True)
        return

    tot_same = tot_both = 0
    for it in picked:
        iid = it["id"]
        entry, stats = label_single_item(it, workers, usable_thresh, clean_thresh, only_uncertain)
        if entry.get("skip"):
            print(f"  {iid} ({it['dish']}): Jev skipped (usable={stats['usable_prob']})", flush=True)
            continue
        gt = S.final_mask(iid, human[iid])
        pr = S.final_mask(iid, entry)
        # Map mixed_dish (8) -> 255 in comparison since Jev uses 10 classes without M
        gt = np.where(gt == 8, 255, gt)
        both = (gt != 255) & (pr != 255)
        same = int(((gt == pr) & both).sum())
        cnt = int(both.sum())
        tot_same += same
        tot_both += cnt
        acc = same / max(cnt, 1) * 100.0
        print(f"  {iid} ({it['dish']}): pixel_agree={acc:.1f}% calls={stats['calls']} overrides={stats['overrides']}", flush=True)

    print(f"BENCHMARK OVERALL ({len(picked)} imgs): pixel agreement = {tot_same / max(tot_both, 1) * 100:.1f}%", flush=True)


def main() -> None:
    load_env_if_needed()
    parser = argparse.ArgumentParser(description="Automated TypeSafe Jev SAM region labeler")
    parser.add_argument("--list", default=str(DEFAULT_LIST), help="Input list*.json path, comma-separated paths, or 'all'")
    parser.add_argument("--out", default=str(DEFAULT_OUT), help="Output labels JSON path")
    parser.add_argument("--limit", type=int, default=0, help="Max todo images to process (0 = all)")
    parser.add_argument("--workers", type=int, default=8, help="Concurrent Jev requests per image")
    parser.add_argument("--image-workers", type=int, default=2, help="Concurrent images to process in parallel")
    parser.add_argument("--usable-thresh", type=float, default=0.35, help="Min usable noul score before auto-skip")
    parser.add_argument("--clean-thresh", type=float, default=0.40, help="Min clean_cut noul score before marking X")
    parser.add_argument("--only-uncertain", action="store_true", help="Skip obvious high-conf background regions")
    parser.add_argument("--diverse", action="store_true", help="Round-robin across dishes when using --limit")
    parser.add_argument("--ids-file", default=None, help="Optional JSON list of specific IDs to process")
    parser.add_argument("--overwrite", action="store_true", help="Re-label images already in --out")
    parser.add_argument("--benchmark", type=int, default=0, help="Test Jev on N human-labeled th_* images without saving")
    args = parser.parse_args()

    if args.benchmark > 0:
        run_benchmark(args.benchmark, args.workers, args.usable_thresh, args.clean_thresh, args.only_uncertain)
        return

    if args.list.strip().lower() == "all":
        raw_lists = [str(WORK / fn) for fn in ("list8.json", "list7.json", "list6.json", "list5.json", "list2.json", "list4.json", "list3.json", "list.json")]
    else:
        raw_lists = [s.strip() for s in args.list.split(",") if s.strip()]

    items: List[Dict[str, Any]] = []
    seen_ids: set[str] = set()
    list_names: List[str] = []
    for raw_lp in raw_lists:
        lp = Path(raw_lp)
        if not lp.is_absolute():
            lp = (WORK / lp) if (WORK / lp).exists() else (ROOT / lp)
        if not lp.exists():
            continue
        list_names.append(lp.name)
        for it in json.loads(lp.read_text(encoding="utf-8")):
            iid = str(it.get("id", ""))
            if iid and iid not in seen_ids:
                seen_ids.add(iid)
                items.append(it)

    out_path = Path(args.out)
    if not out_path.is_absolute():
        out_path = ROOT / out_path

    labels: Dict[str, Any] = json.loads(out_path.read_text(encoding="utf-8")) if out_path.exists() else {}
    human_path = ROOT / "training" / "thai_labels.json"
    human_labels: Dict[str, Any] = json.loads(human_path.read_text(encoding="utf-8")) if human_path.exists() else {}
    frozen_ids: set[str] = set()
    try:
        import pyarrow.parquet as pq
        for pf_name in ("thai_sam_val.parquet", "thai_sam_test.parquet", "foodcal_test.parquet"):
            pfp = CACHE / pf_name
            if pfp.exists():
                frozen_ids.update(r["id"] for r in pq.read_table(pfp, columns=["id"]).to_pylist() if r.get("id"))
    except Exception:
        pass
    lock = threading.Lock()

    only_ids: Optional[set[str]] = None
    if args.ids_file:
        ip = Path(args.ids_file)
        if not ip.is_absolute():
            ip = ROOT / ip
        only_ids = set(str(x) for x in json.loads(ip.read_text(encoding="utf-8")))

    todo = [
        it for it in items
        if (WORK / f"{it['id']}.npz").exists()
        and (WORK / f"{it['id']}.jpg").exists()
        and (only_ids is None or it["id"] in only_ids)
        and (only_ids is not None or (it.get("split", "train") == "train" and it["id"] not in frozen_ids))
        and (args.overwrite or (it["id"] not in labels and it["id"] not in human_labels))
    ]
    if args.diverse and args.limit > 0 and todo:
        by_dish: Dict[str, List[Dict[str, Any]]] = {}
        for it in todo:
            by_dish.setdefault(str(it.get("dish") or "Unknown"), []).append(it)
        picked: List[Dict[str, Any]] = []
        dish_keys = list(by_dish.keys())
        while len(picked) < args.limit and any(by_dish.values()):
            for dk in dish_keys:
                if by_dish[dk]:
                    picked.append(by_dish[dk].pop(0))
                    if len(picked) >= args.limit:
                        break
        todo = picked
    elif args.limit > 0:
        todo = todo[:args.limit]

    print(f"Processing {len(todo)} images from {','.join(list_names)} -> {out_path} (img_workers={args.image_workers}, region_workers={args.workers})", flush=True)
    done_n = skip_n = err_n = total_calls = completed_n = 0
    batch_ids: List[str] = []
    t0 = time.perf_counter()

    def _run_one(it: Dict[str, Any]) -> Tuple[Dict[str, Any], Dict[str, Any], Dict[str, Any]]:
        entry, stats = label_single_item(
            it,
            workers=args.workers,
            usable_thresh=args.usable_thresh,
            clean_thresh=args.clean_thresh,
            only_uncertain=args.only_uncertain,
        )
        return it, entry, stats

    dirty = False
    img_pool = concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.image_workers))
    try:
        fut_map = {img_pool.submit(_run_one, it): it for it in todo}
        for fut in concurrent.futures.as_completed(fut_map):
            it = fut_map[fut]
            completed_n += 1
            try:
                _, entry, stats = fut.result()
            except Exception as exc:
                err_n += 1
                print(f"[{completed_n}/{len(todo)}] {it['id']} ({it['dish']}): ERROR {exc}", flush=True)
                continue

            with lock:
                labels[it["id"]] = entry
                dirty = True
                batch_ids.append(it["id"])
                if len(batch_ids) % 5 == 0:
                    atomic_write_json(out_path, labels)
                    dirty = False
                if len(batch_ids) % 10 == 0:
                    LAST_BATCH_FILE.write_text(json.dumps(batch_ids, ensure_ascii=False, indent=2), encoding="utf-8")

            total_calls += stats["calls"]
            if stats["skipped"]:
                skip_n += 1
                reason = stats.get("reason", "skip")
                print(f"[{completed_n}/{len(todo)}] {it['id']} ({it['dish']}): AUTO-SKIP ({reason}, usable={stats['usable_prob']})", flush=True)
            else:
                done_n += 1
                print(
                    f"[{completed_n}/{len(todo)}] {it['id']} ({it['dish']}): OK "
                    f"checked={stats['checked']}/{stats['regions']} overrides={stats['overrides']} calls={stats['calls']}",
                    flush=True,
                )
    finally:
        if dirty:
            try:
                atomic_write_json(out_path, labels)
            except Exception as exc:
                print(f"Warning: final atomic_write_json failed: {exc}", flush=True)
        img_pool.shutdown(wait=False, cancel_futures=True)

    if batch_ids:
        LAST_BATCH_FILE.write_text(json.dumps(batch_ids, ensure_ascii=False, indent=2), encoding="utf-8")

    dt = time.perf_counter() - t0
    print(f"Finished in {dt:.1f}s: labeled={done_n}, auto_skipped={skip_n}, errors={err_n}, total_jev_calls={total_calls}", flush=True)


if __name__ == "__main__":
    main()
