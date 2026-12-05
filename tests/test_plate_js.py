"""The web demo scores plates in the browser (public/lib/plate.js). It must give the same numbers as
backend/nutrition.py, so random class-area mixes are scored by both and compared."""

import json
import os
import random
import shutil
import subprocess
import sys

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

from backend.nutrition import advice, daily_balance, next_meal_tip, plate_area  # noqa: E402

CLASSES = ["background", "rice", "other_starch", "animal_protein", "egg", "plant_protein",
           "vegetable", "fruit", "mixed_dish", "sweets", "liquid"]


@pytest.mark.skipif(shutil.which("node") is None, reason="node not installed")
def test_js_matches_python():
    rng = random.Random(3)
    cases = []
    for _ in range(300):
        picked = rng.sample(CLASSES, rng.randint(1, 6))
        cases.append({c: round(rng.random() * 0.4, 4) for c in picked})
    cases += [{"fruit": 0.3}, {"background": 1.0}, {"liquid": 0.5, "rice": 0.1}]
    js = (
        "import('" + os.path.join(ROOT, "public", "lib", "plate.js").replace("\\", "/").replace("C:", "file:///C:")
        + "').then(m => { const cs = JSON.parse(require('fs').readFileSync(0, 'utf8'));"
        " console.log(JSON.stringify(cs.map(c => { const p = m.plateArea(c); return [p.ratio, p.score, m.advice(p)]; }))); })"
    )
    out = subprocess.run(["node", "-e", js], input=json.dumps(cases), capture_output=True, text=True, check=True,
                         encoding="utf-8")
    got = json.loads(out.stdout)
    for c, (ratio, score, tips) in zip(cases, got):
        p = plate_area(c)
        assert p["plate_211"]["ratio"] == pytest.approx(ratio, abs=0.051), c
        assert p["plate_211"]["score"] == score, c
        if score is not None:
            assert advice(p, None) == tips, c


@pytest.mark.skipif(shutil.which("node") is None, reason="node not installed")
def test_js_profiles_and_daily_balance_match_python():
    rng = random.Random(42)
    profiles = ["standard", "active", "endurance"]
    plate_cases = []
    for prof in profiles:
        for _ in range(40):
            picked = rng.sample(CLASSES, rng.randint(1, 6))
            plate_cases.append((prof, {c: round(rng.random() * 0.4, 4) for c in picked}))
    balance_cases = []
    for prof in profiles:
        for _ in range(25):
            meals = []
            for _ in range(rng.randint(1, 5)):
                v, c = rng.random(), rng.random()
                p = rng.random()
                tot = v + c + p
                mt = rng.choice(["main_meal", "snack", "drink"])
                meals.append({
                    "ratio": {"veg": round(v / tot * 100, 1), "carb": round(c / tot * 100, 1), "protein": round(p / tot * 100, 1)},
                    "meal_type": mt,
                })
            balance_cases.append((prof, meals))

    plate_url = os.path.join(ROOT, "public", "lib", "plate.js").replace("\\", "/").replace("C:", "file:///C:")
    js = (
        f"import('{plate_url}').then(m => {{"
        " const inp = JSON.parse(require('fs').readFileSync(0, 'utf8'));"
        " const plates = inp.plates.map(([prof, c]) => { const p = m.plateArea(c, prof); return [p.ratio, p.score, m.advice(p, prof)]; });"
        " const bals = inp.bals.map(([prof, ms]) => { const b = m.dailyBalance(ms, prof); return b ? [b.ratio, b.score, b.nextMeal] : null; });"
        " console.log(JSON.stringify({plates, bals})); })"
    )
    out = subprocess.run(
        ["node", "-e", js],
        input=json.dumps({"plates": plate_cases, "bals": balance_cases}),
        capture_output=True, text=True, check=True, encoding="utf-8",
    )
    got = json.loads(out.stdout)

    for (prof, c), (ratio, score, tips) in zip(plate_cases, got["plates"]):
        p = plate_area(c, profile=prof)
        assert p["plate_211"]["ratio"] == pytest.approx(ratio, abs=0.051), (prof, c)
        assert p["plate_211"]["score"] == score, (prof, c)
        if score is not None:
            assert advice(p, None, profile=prof) == tips, (prof, c)

    for (prof, meals), js_bal in zip(balance_cases, got["bals"]):
        py_bal = daily_balance(meals, profile=prof)
        assert py_bal is not None and js_bal is not None
        ratio, score, tip = js_bal
        assert py_bal["ratio"] == pytest.approx(ratio, abs=0.101), (prof, meals)
        assert py_bal["score"] == score, (prof, meals)
        assert next_meal_tip(py_bal["ratio"], profile=prof) == next_meal_tip(ratio, profile=prof)
        if py_bal["ratio"] == ratio:
            assert py_bal["next_meal"] == tip, (prof, meals)
