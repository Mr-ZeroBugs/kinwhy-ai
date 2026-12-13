import base64
import io
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from fastapi.testclient import TestClient  # noqa: E402
from PIL import Image  # noqa: E402

from backend import app as app_module  # noqa: E402
from backend import decision  # noqa: E402

client = TestClient(app_module.app)


def _jpeg_bytes(color=(200, 180, 100), size=(96, 64)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, format="JPEG")
    return buf.getvalue()


def test_health():
    r = client.get("/api/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["energy_levels"] == [1600, 2000, 2400]
    assert "vlm_configured" not in body


def test_access_code_on_analyze_image(monkeypatch):
    monkeypatch.setenv("APP_ACCESS_CODE", "secret")
    r = client.post("/api/analyze-image", files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")})
    assert r.status_code == 401
    r = client.post(
        "/api/analyze-image",
        files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")},
        headers={"X-Access-Code": "secret"},
    )
    assert r.status_code == 200


def test_analyze_image_runs_server_model():
    r = client.post(
        "/api/analyze-image",
        files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")},
        data={"energy_level": "2000"},
    )
    assert r.status_code == 200, r.text
    body = r.json()
    assert "is_food" in body and body["image_size"] == [96, 64]
    if body["is_food"]:
        assert body["overlay_png_b64"]


def test_analyze_image_rejects_non_image():
    r = client.post("/api/analyze-image", files={"image": ("a.txt", b"hello", "text/plain")})
    assert r.status_code == 400


def test_analyze_image_rejects_bad_energy():
    r = client.post(
        "/api/analyze-image",
        files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")},
        data={"energy_level": "999"},
    )
    assert r.status_code == 400


def test_analyze_image_on_real_meal():
    sample = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "public",
        "samples",
        "chicken_broccoli_rice.jpg",
    )
    with open(sample, "rb") as f:
        r = client.post("/api/analyze-image", files={"image": ("m.jpg", f.read(), "image/jpeg")})
    body = r.json()
    assert r.status_code == 200 and body["is_food"]
    assert body["plate"]["plate_211"]["score"] is not None
    assert base64.b64decode(body["overlay_png_b64"]).startswith(b"\x89PNG")


def test_analyze_image_decision_early_return_and_snack(monkeypatch):
    async def fake_reject(_data, timeout=1.2):
        return {"is_food": False, "food_prob": 0.05, "meal_type": "main_meal", "weight": 1.0, "provider": "typesafe:jev-latest"}

    monkeypatch.setattr(decision, "classify_meal", fake_reject)
    r = client.post("/api/analyze-image", files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")})
    assert r.status_code == 200
    body = r.json()
    assert body["is_food"] is False and body["decision_rejected"] is True

    async def fake_snack(_data, timeout=1.2):
        return {"is_food": True, "food_prob": 0.99, "meal_type": "snack", "weight": 0.35, "provider": "typesafe:jev-latest"}

    monkeypatch.setattr(decision, "classify_meal", fake_snack)
    sample = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "public",
        "samples",
        "chicken_broccoli_rice.jpg",
    )
    with open(sample, "rb") as f:
        r2 = client.post("/api/analyze-image", files={"image": ("m.jpg", f.read(), "image/jpeg")})
    assert r2.status_code == 200
    b2 = r2.json()
    assert b2["is_food"] is True
    assert b2["meal_type"] == "snack" and b2["meal_weight"] == 0.35


def test_rate_limit_returns_429(monkeypatch):
    from backend import ratelimit

    monkeypatch.setattr(ratelimit.limiter, "per_minute", 2)
    monkeypatch.setattr(ratelimit.limiter, "_hits", {})
    codes = [
        client.post(
            "/api/analyze-image",
            files={"image": ("a.jpg", _jpeg_bytes(), "image/jpeg")},
            headers={"X-Forwarded-For": "203.0.113.9"},
        ).status_code
        for _ in range(3)
    ]
    assert codes == [200, 200, 429]
