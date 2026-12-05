"""Thai 5-food-group plate analysis.

Two independent measurements, never mixed together:

1. Plate area (from our own segmentation model, runs in the browser)
   -> share of the plate covered by หมู่ 1-4, scored against the 2:1:1 healthy plate
      (ผัก 2 : ข้าว-แป้ง 1 : เนื้อสัตว์ 1, i.e. half the plate vegetables).
      2:1:1 is defined by plate area, so this is what we score.

2. Amount (from the vision-language model, optional)
   -> estimated servings in the Thai Food-Based Dietary Guideline units (ธงโภชนาการ):
      ข้าว-แป้ง = ทัพพี, ผัก = ทัพพี, ผลไม้ = ส่วน, เนื้อสัตว์ = ช้อนกินข้าว, น้ำมัน/น้ำตาล = ช้อนชา,
      compared with one meal's share (1/3) of the daily recommendation.
"""

from __future__ import annotations

from typing import Dict, List, Optional

from backend.taxonomy import (
    CLASS_NAMES_TH,
    CLASS_TO_GROUP_SPLIT,
    GROUP_KEYS,
    GROUP_LABELS_TH,
    GROUP_SHORT_TH,
    MIXED_CLASSES,
    NON_PLATE_FOOD_CLASSES,
)

PLATE_GROUPS = ["g1_protein", "g2_carb", "g3_veg", "g4_fruit"]

# ธงโภชนาการ (Thai food-based dietary guideline), daily amounts per energy level.
# Sources: กรมอนามัย ธงโภชนาการ (1,600 / 2,000 / 2,400 kcal tiers); oil and sugar use the
# กรมอนามัย "หวาน มัน เค็ม 6:6:1" daily limits (sugar 6 tsp, oil 6 tsp, salt 1 tsp).
DAILY_TARGETS: Dict[int, Dict[str, float]] = {
    1600: {"g2_carb": 8, "g3_veg": 4, "g4_fruit": 3, "g1_protein": 6, "g5_fat": 6, "sugar": 6},
    2000: {"g2_carb": 10, "g3_veg": 5, "g4_fruit": 4, "g1_protein": 9, "g5_fat": 6, "sugar": 6},
    2400: {"g2_carb": 12, "g3_veg": 6, "g4_fruit": 5, "g1_protein": 12, "g5_fat": 6, "sugar": 6},
}
ENERGY_LEVEL_HINT_TH: Dict[int, str] = {
    1600: "เด็ก 6-13 ปี, หญิงวัยทำงาน, ผู้สูงอายุ",
    2000: "วัยรุ่น 14-25 ปี, ชายวัยทำงาน",
    2400: "หญิง-ชายที่ใช้พลังงานมาก เช่น เกษตรกร นักกีฬา",
}
MEALS_PER_DAY = 3

UNITS: Dict[str, Dict[str, str]] = {
    "g1_protein": {"unit": "spoon", "unit_th": "ช้อนกินข้าว"},
    "g2_carb": {"unit": "ladle", "unit_th": "ทัพพี"},
    "g3_veg": {"unit": "ladle", "unit_th": "ทัพพี"},
    "g4_fruit": {"unit": "portion", "unit_th": "ส่วน"},
    "g5_fat": {"unit": "tsp", "unit_th": "ช้อนชา"},
}

DEFAULT_PROFILE = "standard"

PLATE_PROFILES: Dict[str, Dict[str, object]] = {
    "standard": {
        "id": "standard",
        "code": "2:1:1",
        "label_th": "ทั่วไป / เบาหวาน / ผู้สูงอายุ",
        "short_th": "ทั่วไป · เบาหวาน · สูงวัย",
        "source_th": "กรมอนามัย / สสส., ADA Diabetes Plate 2025, Harvard Plate",
        "target": {"veg": 50.0, "carb": 25.0, "protein": 25.0},
    },
    "active": {
        "id": "active",
        "code": "1.5:1.5:1",
        "label_th": "ออกกำลังกายประจำ",
        "short_th": "ออกกำลังกายประจำ",
        "source_th": "USOPC & UCCS Athlete's Plate® (Moderate)",
        "target": {"veg": 37.5, "carb": 37.5, "protein": 25.0},
    },
    "endurance": {
        "id": "endurance",
        "code": "1:2:1",
        "label_th": "ซ้อมหนัก / นักกีฬา",
        "short_th": "ซ้อมหนัก · นักกีฬา",
        "source_th": "USOPC & UCCS Athlete's Plate® (Hard)",
        "target": {"veg": 25.0, "carb": 50.0, "protein": 25.0},
    },
}

PLATE_211_TARGET = PLATE_PROFILES["standard"]["target"]

MEAL_WEIGHTS: Dict[str, float] = {
    "main_meal": 1.0,
    "snack": 0.35,
    "drink": 0.35,
}

# Below this fraction of the image covered by food, the photo is treated as "no food".
MIN_FOOD_COVERAGE = 0.02


def _round(x: float, nd: int = 1) -> float:
    return round(float(x) + 0.0, nd)


def get_profile(profile: Optional[str] = DEFAULT_PROFILE) -> Dict[str, object]:
    key = str(profile or DEFAULT_PROFILE).strip().lower()
    return PLATE_PROFILES.get(key, PLATE_PROFILES[DEFAULT_PROFILE])


def meal_weight(meal_type: Optional[str]) -> float:
    if not meal_type:
        return 1.0
    return MEAL_WEIGHTS.get(str(meal_type).strip().lower(), 1.0)


def score_ratio(ratio: Dict[str, float], profile: Optional[str] = DEFAULT_PROFILE) -> float:
    """Linearly map L1 deviation from target profile onto 0..100 (worst case = 150 because min share = 25%)."""
    target: Dict[str, float] = get_profile(profile)["target"]  # type: ignore[assignment]
    deviation = sum(abs(float(ratio.get(k, 0.0)) - target[k]) for k in ("veg", "carb", "protein"))
    return _round(max(0.0, 100.0 * (1.0 - deviation / 150.0)), 0)


def plate_area(
    class_areas: Dict[str, float],
    mixed_split: Optional[Dict[str, float]] = None,
    profile: Optional[str] = DEFAULT_PROFILE,
) -> Dict[str, object]:
    """Convert per-class pixel fractions into plate-area shares of หมู่ 1-4.

    class_areas: {className: fraction of the whole image, 0..1}
    mixed_split: optional per-group split for mixed-dish pixels (from the VLM); replaces the
                 default typical split for "mixed_dish"/"fried_rice" when given.
    """
    prof = get_profile(profile)
    target: Dict[str, float] = prof["target"]  # type: ignore[assignment]
    group_area = {g: 0.0 for g in PLATE_GROUPS}
    food_area = 0.0
    liquid_area = 0.0
    unknown: List[str] = []
    for name, frac in class_areas.items():
        frac = max(0.0, float(frac))
        if name == "background" or frac == 0.0:
            continue
        if name in NON_PLATE_FOOD_CLASSES:
            liquid_area += frac
            continue
        split = CLASS_TO_GROUP_SPLIT.get(name)
        if split is None:
            unknown.append(name)
            continue
        if name in MIXED_CLASSES and mixed_split:
            split = _normalize(mixed_split, PLATE_GROUPS) or split
        food_area += frac
        for g, w in split.items():
            if g in group_area:
                group_area[g] += frac * w

    total = sum(group_area.values())
    pct = {g: (_round(group_area[g] / total * 100.0) if total > 0 else 0.0) for g in PLATE_GROUPS}

    # Plate ratio counts vegetables against starch and protein. Fruit is recommended separately
    # (eaten after the meal), so it is reported but not part of the ratio.
    main = group_area["g3_veg"] + group_area["g2_carb"] + group_area["g1_protein"]
    if main > 0:
        r211 = {
            "veg": _round(group_area["g3_veg"] / main * 100.0),
            "carb": _round(group_area["g2_carb"] / main * 100.0),
            "protein": _round(group_area["g1_protein"] / main * 100.0),
        }
        score = score_ratio(r211, str(prof["id"]))
    else:
        r211 = {"veg": 0.0, "carb": 0.0, "protein": 0.0}
        score = None

    return {
        "food_coverage": _round(food_area + liquid_area, 4),
        "group_pct": pct,
        "plate_211": {"profile": prof["id"], "ratio": r211, "target": target, "score": score},
        "liquid_coverage": _round(liquid_area, 4),
        "unknown_classes": unknown,
        "mixed_split_source": "vlm" if mixed_split else "default",
    }


def _normalize(d: Dict[str, float], keys: List[str]) -> Optional[Dict[str, float]]:
    vals = {k: max(0.0, float(d.get(k, 0.0))) for k in keys}
    s = sum(vals.values())
    if s <= 0:
        return None
    return {k: v / s for k, v in vals.items()}


def servings_vs_target(
    servings: Dict[str, float],
    sugar_tsp: Optional[float],
    energy_level: int = 2000,
) -> Dict[str, object]:
    """Compare one meal's estimated servings with 1/3 of the daily ธงโภชนาการ amount."""
    daily = DAILY_TARGETS.get(energy_level, DAILY_TARGETS[2000])
    rows = []
    for g in GROUP_KEYS:
        meal_target = daily[g] / MEALS_PER_DAY
        amount = max(0.0, float(servings.get(g, 0.0)))
        ratio = amount / meal_target if meal_target > 0 else 0.0
        if g == "g5_fat":
            status = "over" if ratio > 1.15 else "ok"
        elif ratio < 0.6:
            status = "low"
        elif ratio > 1.5:
            status = "high"
        else:
            status = "ok"
        rows.append({
            "group": g,
            "label_th": GROUP_LABELS_TH[g],
            "amount": _round(amount),
            "unit_th": UNITS[g]["unit_th"],
            "meal_target": _round(meal_target),
            "daily_target": daily[g],
            "status": status,
        })
    sugar = None
    if sugar_tsp is not None:
        sugar_target = daily["sugar"] / MEALS_PER_DAY
        sugar = {
            "amount": _round(sugar_tsp),
            "unit_th": "ช้อนชา",
            "meal_target": _round(sugar_target),
            "status": "over" if sugar_tsp > sugar_target * 1.15 else "ok",
        }
    return {"energy_level": energy_level, "energy_hint_th": ENERGY_LEVEL_HINT_TH.get(energy_level, ""),
            "groups": rows, "sugar": sugar}


def advice(
    area: Dict[str, object],
    amounts: Optional[Dict[str, object]] = None,
    profile: Optional[str] = None,
) -> List[str]:
    tips: List[str] = []
    plate_info: Dict[str, object] = area.get("plate_211") or {}  # type: ignore[assignment]
    prof = get_profile(profile if profile is not None else plate_info.get("profile"))  # type: ignore[arg-type]
    target: Dict[str, float] = prof["target"]  # type: ignore[assignment]
    # Whole percentages rounded half-up, the same way the apps display them.
    r = {k: float(int(v + 0.5)) for k, v in plate_info["ratio"].items()}  # type: ignore[index]
    if plate_info.get("score") is not None:
        if prof["id"] == "standard":
            if r["veg"] < 35:
                tips.append(f"ผักมีแค่ {r['veg']:.0f}% ของจาน (เป้าหมายครึ่งจาน) ลองเพิ่มผักอีก 1-2 ทัพพี")
            if r["carb"] > 35:
                tips.append(f"ข้าว-แป้งกินพื้นที่ {r['carb']:.0f}% ของจาน (เป้าหมาย 1 ใน 4) ลองลดข้าวลง หรือเปลี่ยนเป็นข้าวกล้อง")
            if r["protein"] < 15:
                tips.append("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้")
            elif r["protein"] > 35:
                tips.append(f"เนื้อสัตว์ {r['protein']:.0f}% ของจาน มากกว่าเป้า 1 ใน 4 ลองเพิ่มผักแทน")
        else:
            if r["veg"] < target["veg"] - 15:
                tips.append(f"ผักมีแค่ {r['veg']:.0f}% ของจาน (เป้า {prof['code']} คือ {target['veg']:g}%) ลองเพิ่มผักอีก 1-2 ทัพพี")
            if r["carb"] > target["carb"] + 10:
                tips.append(f"ข้าว-แป้งกินพื้นที่ {r['carb']:.0f}% ของจาน (เป้า {prof['code']} คือ {target['carb']:g}%) ลองลดข้าวลงเล็กน้อย")
            elif r["carb"] < target["carb"] - 15:
                tips.append(f"ข้าว-แป้งมี {r['carb']:.0f}% ของจาน น้อยกว่าเป้า {prof['code']} ({target['carb']:g}%) เติมข้าวหรือแป้งเพิ่มได้")
            if r["protein"] < target["protein"] - 10:
                tips.append("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้")
            elif r["protein"] > target["protein"] + 10:
                tips.append(f"เนื้อสัตว์ {r['protein']:.0f}% ของจาน มากกว่าเป้า {target['protein']:g}% ลองเพิ่มผักแทน")
    if amounts:
        for row in amounts["groups"]:  # type: ignore[index]
            if row["group"] == "g5_fat" and row["status"] == "over":
                tips.append(
                    f"น้ำมันประมาณ {row['amount']} ช้อนชา เกิน 1 ใน 3 ของที่ควรได้ต่อวัน ({row['meal_target']} ช้อนชา) "
                    "ลองเลือกเมนูต้ม นึ่ง ย่าง แทนทอดหรือผัด"
                )
            if row["group"] == "g4_fruit" and row["amount"] == 0:
                tips.append("มื้อนี้ยังไม่มีผลไม้ (หมู่ 4) กินผลไม้หวานน้อยหลังอาหาร 1 ส่วนได้")
        sugar = amounts.get("sugar")  # type: ignore[union-attr]
        if sugar and sugar["status"] == "over":
            tips.append(f"น้ำตาลประมาณ {sugar['amount']} ช้อนชา ค่อนข้างหวาน (ไม่ควรเกิน 6 ช้อนชาต่อวัน)")
    if not tips:
        if prof["id"] == "standard":
            tips.append("สัดส่วนจานนี้ใกล้เคียง 2:1:1 ดีแล้ว")
        else:
            tips.append(f"สัดส่วนจานนี้ใกล้เคียงโปรไฟล์ {prof['code']} ดีแล้ว")
    return tips


def next_meal_tip(ratio: Dict[str, float], profile: Optional[str] = DEFAULT_PROFILE) -> str:
    prof = get_profile(profile)
    target: Dict[str, float] = prof["target"]  # type: ignore[assignment]
    delta = {k: float(ratio.get(k, 0.0)) - target[k] for k in ("veg", "carb", "protein")}
    if delta["veg"] <= -8 and delta["carb"] >= 8:
        return "วันนี้แป้งเกินเป้าและผักยังขาด มื้อถัดไปลองลดข้าวลงครึ่งหนึ่งแล้วเพิ่มผัก 1-2 ทัพพี"
    if delta["veg"] <= -8:
        return "วันนี้ผักยังขาดจากเป้า ลองเพิ่มผักอีก 1-2 ทัพพีในมื้อถัดไป (เช่น ผัดผัก ต้มจืด หรือสลัด)"
    if delta["protein"] <= -8:
        return "วันนี้โปรตีนยังน้อยกว่าเป้า มื้อถัดไปลองเติมไข่ ปลา อกไก่ หรือเต้าหู้เพิ่ม"
    if delta["carb"] <= -8:
        return "วันนี้ข้าว-แป้งยังน้อยกว่าเป้า มื้อถัดไปเติมข้าวหรือแป้งเพิ่มเพื่อให้พลังงานพอดี"
    if delta["carb"] >= 8:
        return "วันนี้ข้าว-แป้งเกินเป้าเล็กน้อย มื้อถัดไปลองลดข้าวและเน้นกับข้าวที่มีผักกับโปรตีน"
    if delta["protein"] >= 8:
        return "วันนี้โปรตีนค่อนข้างสูง มื้อถัดไปลองเน้นผักให้มากขึ้นเพื่อให้สมดุลตลอดวัน"
    return f"ภาพรวมวันนี้สมดุลใกล้เคียงเป้า {prof['code']} ดีมาก รักษาสัดส่วนนี้ต่อในมื้อถัดไปได้เลย"


def daily_balance(
    meals: List[Dict[str, object]],
    profile: Optional[str] = DEFAULT_PROFILE,
) -> Optional[Dict[str, object]]:
    """Weighted cumulative daily plate balance across meals (Main Meal = 1.0, Snack = 0.35)."""
    prof = get_profile(profile)
    target: Dict[str, float] = prof["target"]  # type: ignore[assignment]
    sum_v = 0.0
    sum_c = 0.0
    sum_p = 0.0
    w_sum = 0.0
    n = 0
    for m in meals:
        r = m.get("ratio")
        if not isinstance(r, dict):
            plate = m.get("plate")
            if isinstance(plate, dict) and isinstance(plate.get("plate_211"), dict):
                r = plate["plate_211"].get("ratio")
        if not isinstance(r, dict):
            continue
        veg = max(0.0, float(r.get("veg", 0.0)))
        carb = max(0.0, float(r.get("carb", 0.0)))
        prot = max(0.0, float(r.get("protein", 0.0)))
        if veg + carb + prot <= 0:
            continue
        raw_w = m.get("weight")
        w = float(raw_w) if raw_w is not None else meal_weight(m.get("meal_type"))  # type: ignore[arg-type]
        if w <= 0:
            continue
        sum_v += veg * w
        sum_c += carb * w
        sum_p += prot * w
        w_sum += w
        n += 1
    if n == 0 or w_sum <= 0:
        return None
    ratio = {
        "veg": _round(sum_v / w_sum, 1),
        "carb": _round(sum_c / w_sum, 1),
        "protein": _round(sum_p / w_sum, 1),
    }
    score = score_ratio(ratio, str(prof["id"]))
    delta = {k: _round(ratio[k] - target[k], 1) for k in ("veg", "carb", "protein")}
    return {
        "ratio": ratio,
        "score": score,
        "profile": prof["id"],
        "target": target,
        "meal_count": n,
        "total_weight": _round(w_sum, 2),
        "delta": delta,
        "next_meal": next_meal_tip(ratio, str(prof["id"])),
    }


def build_result(
    seg: Dict[str, object],
    vlm: Optional[Dict[str, object]],
    energy_level: int = 2000,
    vlm_error: Optional[str] = None,
    profile: Optional[str] = DEFAULT_PROFILE,
) -> Dict[str, object]:
    """Fuse the browser segmentation summary with the (optional) VLM reading of the dish."""
    class_areas: Dict[str, float] = dict(seg.get("class_areas") or {})  # type: ignore[arg-type]
    food_prob = float(seg.get("food_prob", 1.0))  # type: ignore[arg-type]

    mixed_split = None
    if vlm and vlm.get("is_food"):
        mixed_split = vlm.get("mixed_dish_split")  # type: ignore[assignment]
    area = plate_area(class_areas, mixed_split=mixed_split, profile=profile)

    seg_says_food = food_prob >= 0.5 and area["food_coverage"] >= MIN_FOOD_COVERAGE  # type: ignore[operator]
    warnings: List[str] = []
    if vlm is not None:
        is_food = bool(vlm.get("is_food"))
        if is_food != seg_says_food:
            warnings.append(
                "โมเดลแบ่งพื้นที่กับโมเดลอ่านเมนูเห็นไม่ตรงกันว่าภาพนี้เป็นอาหารหรือไม่ ผลอาจคลาดเคลื่อน"
            )
    else:
        is_food = seg_says_food
        if vlm_error:
            warnings.append(f"ประเมินปริมาณ/ไขมันไม่ได้ ({vlm_error}) แสดงเฉพาะสัดส่วนพื้นที่จาน")

    if not is_food:
        return {
            "is_food": False,
            "message_th": "ไม่พบจานอาหารชัดเจนในภาพ ลองถ่ายจากด้านบนให้เห็นจานเต็มเฟรม",
            "seg": {"food_prob": round(food_prob, 3), "food_coverage": area["food_coverage"]},
            "warnings": warnings,
        }

    amounts = None
    items: List[Dict[str, object]] = []
    if vlm is not None:
        servings = {g: 0.0 for g in GROUP_KEYS}
        for it in vlm.get("items", []):  # type: ignore[union-attr]
            g = it.get("group")
            if g in servings:
                servings[g] += max(0.0, float(it.get("amount", 0.0)))
            items.append({
                "name_th": it.get("name_th", ""),
                "group": g,
                "group_short_th": GROUP_SHORT_TH.get(str(g), ""),
                "amount": _round(float(it.get("amount", 0.0))),
                "unit_th": UNITS.get(str(g), {}).get("unit_th", ""),
            })
        servings["g5_fat"] += max(0.0, float(vlm.get("oil_tsp", 0.0) or 0.0))
        amounts = servings_vs_target(servings, vlm.get("sugar_tsp"), energy_level)  # type: ignore[arg-type]

        # Cross-check: a group the VLM sees in quantity but the segmenter finds nowhere.
        for g in PLATE_GROUPS:
            if servings[g] >= 1.0 and area["group_pct"][g] < 2.0:  # type: ignore[index]
                warnings.append(
                    f"ตรวจพบ{GROUP_SHORT_TH[g]}จากการอ่านเมนู แต่แบ่งพื้นที่ในภาพไม่เจอ (อาจถูกบังหรือปนอยู่ในอาหาร)"
                )

    detected = sorted(
        ({"class": k, "name_th": CLASS_NAMES_TH.get(k, k), "pct_of_image": _round(v * 100.0)}
         for k, v in class_areas.items() if k != "background" and v > 0.002),
        key=lambda x: -x["pct_of_image"],
    )

    return {
        "is_food": True,
        "dish_name_th": (vlm or {}).get("dish_name_th") or None,
        "cooking_method_th": (vlm or {}).get("cooking_method_th") or None,
        "plate": area,
        "detected_classes": detected,
        "items": items,
        "amounts": amounts,
        "fat": {
            "oil_tsp": _round(float(vlm.get("oil_tsp", 0.0) or 0.0)) if vlm else None,
            "source": "vlm" if vlm else "unavailable",
            "note_th": (vlm or {}).get("fat_note_th")
            or "ไขมันมองไม่เห็นจากภาพโดยตรง ต้องอาศัยการอ่านเมนูและวิธีปรุง",
        },
        "advice": advice(area, amounts),
        "warnings": warnings,
        "confidence_note_th": (vlm or {}).get("uncertainty_note_th"),
        "seg": {"food_prob": round(food_prob, 3), "model": seg.get("model_version")},
    }
