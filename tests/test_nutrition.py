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


def test_mixed_dish_default_split_still_works():
    default = plate_area({"mixed_dish": 0.4})
    assert default["group_pct"]["g2_carb"] == 65.0
    assert default["mixed_split_source"] == "default"


def test_legacy_v2_class_names_still_map():
    a = plate_area({"leafy_greens": 0.1, "root_veg": 0.1, "fried_rice": 0.0, "meat_cooked": 0.1, "rice": 0.1})
    assert a["plate_211"]["ratio"] == {"veg": 50.0, "carb": 25.0, "protein": 25.0}


def test_non_food_photo_is_rejected():
    r = build_result({"class_areas": {"background": 0.99, "vegetable": 0.005}, "food_prob": 0.1})
    assert r["is_food"] is False


def test_area_only_result_returns_plate_and_advice():
    r = build_result({"class_areas": {"vegetable": 0.3, "rice": 0.15, "animal_protein": 0.15}, "food_prob": 0.97})
    assert r["is_food"] is True
    assert r["plate"]["plate_211"]["score"] == 100
    assert r["advice"]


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
