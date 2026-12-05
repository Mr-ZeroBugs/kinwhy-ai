import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from backend.nutrition import (  # noqa: E402
    build_result,
    daily_balance,
    meal_weight,
    next_meal_tip,
    plate_area,
    score_ratio,
    servings_vs_target,
)


def test_perfect_211_plate_scores_100():
    a = plate_area({"background": 0.4, "vegetable": 0.30, "rice": 0.15, "animal_protein": 0.15})
    assert a["plate_211"]["ratio"] == {"veg": 50.0, "carb": 25.0, "protein": 25.0}
    assert a["plate_211"]["score"] == 100


def test_all_rice_plate_scores_low():
    a = plate_area({"rice": 0.5})
    assert a["plate_211"]["ratio"]["carb"] == 100.0
    # deviation 50 + 75 + 25 = 150 -> score 0
    assert a["plate_211"]["score"] == 0


def test_fruit_reported_but_not_in_211_ratio():
    a = plate_area({"vegetable": 0.2, "rice": 0.1, "animal_protein": 0.1, "fruit": 0.2})
    assert a["group_pct"]["g4_fruit"] == 33.3
    assert a["plate_211"]["ratio"] == {"veg": 50.0, "carb": 25.0, "protein": 25.0}


def test_liquid_excluded_from_plate_but_counted_as_food():
    a = plate_area({"liquid": 0.3, "animal_protein": 0.1})
    assert a["group_pct"]["g1_protein"] == 100.0
    assert a["food_coverage"] == 0.4


def test_mixed_dish_uses_vlm_split_when_given():
    default = plate_area({"mixed_dish": 0.4})
    assert default["group_pct"]["g2_carb"] == 65.0
    vlm = plate_area({"mixed_dish": 0.4}, mixed_split={"g1_protein": 1, "g2_carb": 1, "g3_veg": 2, "g4_fruit": 0})
    assert vlm["group_pct"] == {"g1_protein": 25.0, "g2_carb": 25.0, "g3_veg": 50.0, "g4_fruit": 0.0}
    assert vlm["mixed_split_source"] == "vlm"


def test_legacy_v2_class_names_still_map():
    a = plate_area({"leafy_greens": 0.1, "root_veg": 0.1, "fried_rice": 0.0, "meat_cooked": 0.1, "rice": 0.1})
    assert a["plate_211"]["ratio"] == {"veg": 50.0, "carb": 25.0, "protein": 25.0}


def test_servings_status_against_meal_share():
    s = servings_vs_target({"g2_carb": 6, "g3_veg": 0.5, "g1_protein": 3, "g4_fruit": 1.3, "g5_fat": 4},
                           sugar_tsp=1, energy_level=2000)
    by = {r["group"]: r for r in s["groups"]}
    assert by["g2_carb"]["status"] == "high"      # 6 vs 3.3
    assert by["g3_veg"]["status"] == "low"        # 0.5 vs 1.7
    assert by["g1_protein"]["status"] == "ok"     # 3 vs 3
    assert by["g5_fat"]["status"] == "over"       # 4 vs 2
    assert s["sugar"]["status"] == "ok"


def test_non_food_photo_is_rejected():
    r = build_result({"class_areas": {"background": 0.99, "vegetable": 0.005}, "food_prob": 0.1}, None)
    assert r["is_food"] is False


def test_area_only_result_when_vlm_unavailable():
    r = build_result({"class_areas": {"vegetable": 0.3, "rice": 0.15, "animal_protein": 0.15}, "food_prob": 0.97},
                     None, vlm_error="ยังไม่ได้ตั้งค่า ANTHROPIC_API_KEY")
    assert r["is_food"] is True
    assert r["amounts"] is None
    assert r["fat"]["source"] == "unavailable"
    assert any("ANTHROPIC_API_KEY" in w for w in r["warnings"])


def test_fusion_with_vlm_reading():
    vlm = {
        "is_food": True, "dish_name_th": "ข้าวกะเพราหมูสับไข่ดาว", "cooking_method_th": "ผัด/ทอด",
        "items": [
            {"name_th": "ข้าวสวย", "group": "g2_carb", "amount": 3},
            {"name_th": "หมูสับ", "group": "g1_protein", "amount": 3},
            {"name_th": "ไข่ดาว", "group": "g1_protein", "amount": 2},
            {"name_th": "ถั่วฝักยาว", "group": "g3_veg", "amount": 0.3},
        ],
        "mixed_dish_split": {"g1_protein": 0, "g2_carb": 1, "g3_veg": 0, "g4_fruit": 0},
        "oil_tsp": 3.5, "fat_note_th": "น้ำมันผัดและทอดไข่", "sugar_tsp": 1, "uncertainty_note_th": "",
    }
    seg = {"class_areas": {"rice": 0.2, "animal_protein": 0.15, "egg": 0.08, "vegetable": 0.01}, "food_prob": 0.99}
    r = build_result(seg, vlm, energy_level=2000)
    by = {g["group"]: g for g in r["amounts"]["groups"]}
    assert by["g1_protein"]["amount"] == 5
    assert by["g5_fat"]["amount"] == 3.5 and by["g5_fat"]["status"] == "over"
    assert r["fat"]["source"] == "vlm"
    assert r["plate"]["plate_211"]["ratio"]["veg"] < 5
    assert any("ผัก" in t for t in r["advice"])


def test_disagreement_between_models_is_warned():
    vlm = {"is_food": False, "items": [], "oil_tsp": 0, "sugar_tsp": 0}
    r = build_result({"class_areas": {"rice": 0.3}, "food_prob": 0.9}, vlm)
    assert r["is_food"] is False
    assert r["warnings"]


def test_all_three_plate_profiles():
    assert plate_area({"vegetable": 0.3, "rice": 0.15, "animal_protein": 0.15}, profile="standard")["plate_211"]["score"] == 100
    assert plate_area({"vegetable": 0.15, "rice": 0.15, "animal_protein": 0.10}, profile="active")["plate_211"]["score"] == 100
    assert plate_area({"vegetable": 0.10, "rice": 0.20, "animal_protein": 0.10}, profile="endurance")["plate_211"]["score"] == 100
    # Min target across all 3 profiles is 25%, so 100% of that group hits worst-case deviation 150 -> score 0.
    for prof in ("standard", "active", "endurance"):
        assert score_ratio({"veg": 0.0, "carb": 0.0, "protein": 100.0}, prof) == 0


def test_daily_balance_weights_and_compensation():
    assert meal_weight("main_meal") == 1.0
    assert meal_weight("snack") == 0.35
    assert daily_balance([{"ratio": {"veg": 0, "carb": 0, "protein": 0}}]) is None

    lunch = {"ratio": {"veg": 20.0, "carb": 60.0, "protein": 20.0}, "meal_type": "main_meal"}
    bal1 = daily_balance([lunch], profile="standard")
    assert bal1 is not None and "ลดข้าว" in bal1["next_meal"] and "เพิ่มผัก" in bal1["next_meal"]

    egg_snack = {"ratio": {"veg": 0.0, "carb": 0.0, "protein": 100.0}, "meal_type": "snack"}
    unweighted = daily_balance([{"ratio": {"veg": 50.0, "carb": 25.0, "protein": 25.0}, "weight": 1.0},
                             {"ratio": {"veg": 0.0, "carb": 0.0, "protein": 100.0}, "weight": 1.0}])
    weighted = daily_balance([{"ratio": {"veg": 50.0, "carb": 25.0, "protein": 25.0}, "meal_type": "main_meal"},
                           egg_snack])
    assert unweighted is not None and weighted is not None
    assert weighted["ratio"]["protein"] < unweighted["ratio"]["protein"]
    assert weighted["total_weight"] == 1.35

    dinner = {"ratio": {"veg": 80.0, "carb": 0.0, "protein": 20.0}, "meal_type": "main_meal"}
    bal2 = daily_balance([lunch, dinner], profile="standard")
    assert bal2 is not None and bal2["score"] > bal1["score"]
    assert "ลดข้าว" in next_meal_tip({"veg": 35.0, "carb": 40.0, "protein": 25.0}, "standard")
