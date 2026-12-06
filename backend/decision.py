"""Optional parallel vision decision layer (OOD food guard + main-meal vs snack classification).

Runs concurrently with SegFormer-B2 via asyncio.gather with a tight timeout (default 1.2s).
When unconfigured, offline, or slower than timeout, returns None so SegFormer handles everything.

Environment variables:
  TYPESAFE_API_KEY    Bearer token for TypeSafe System One (Jev) — preferred when set
  TYPESAFE_API_URL    System One endpoint (default "https://api.typesafe.ai/v1/systemone")
  DECISION_PROVIDER   "typesafe", "gemini", or "openai_compat" (auto-detected if omitted)
  GEMINI_API_KEY      API key for Gemini REST generateContent
  DECISION_MODEL      Model name (default "jev-latest" for typesafe, "gemini-2.5-flash-lite" for gemini)
  DECISION_API_URL    Full chat/completions URL for openai_compat provider
  DECISION_API_KEY    Bearer token for openai_compat provider
"""

from __future__ import annotations

import asyncio
import base64
import io
import json
import logging
import os
import urllib.request
from typing import Dict, Optional

from PIL import Image, ImageOps

log = logging.getLogger("kinwhy.decision")

_PROMPT = (
    "Inspect this photo from a wearable meal camera or phone. "
    'Return ONLY JSON: {"is_food": boolean, "meal_type": "main_meal" | "snack" | "drink"}. '
    "is_food is false for empty plates, tables, hands, faces, walls, or non-food scenes. "
    "main_meal = a plated/bowled meal or dish; snack = single small item (1 egg, 1 pastry, small fruit); "
    "drink = beverage/coffee/tea."
)
_WEIGHTS = {"main_meal": 1.0, "snack": 0.35, "drink": 0.35}
_MAX_SIDE = 384


def _provider() -> Optional[str]:
    p = os.environ.get("DECISION_PROVIDER", "").strip().lower()
    if p:
        return p
    if os.environ.get("TYPESAFE_API_KEY"):
        return "typesafe"
    if os.environ.get("DECISION_API_URL") and os.environ.get("DECISION_API_KEY"):
        return "openai_compat"
    if os.environ.get("GEMINI_API_KEY"):
        return "gemini"
    return None


def is_configured() -> bool:
    p = _provider()
    if p == "typesafe":
        return bool(os.environ.get("TYPESAFE_API_KEY"))
    if p == "gemini":
        return bool(os.environ.get("GEMINI_API_KEY"))
    if p == "openai_compat":
        return bool(os.environ.get("DECISION_API_URL") and os.environ.get("DECISION_API_KEY"))
    return False


def _shrink_jpeg(jpeg_bytes: bytes, min_side: int = 0) -> bytes:
    im = ImageOps.exif_transpose(Image.open(io.BytesIO(jpeg_bytes))).convert("RGB")
    w, h = im.size
    if max(w, h) > _MAX_SIDE:
        scale = _MAX_SIDE / float(max(w, h))
        w, h = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    if min_side > 0 and min(w, h) < min_side:
        scale = min_side / float(min(w, h))
        w, h = int(round(w * scale)), int(round(h * scale))
    if max(w, h) > 1568:
        scale = 1568.0 / float(max(w, h))
        w, h = max(280, int(round(w * scale))), max(280, int(round(h * scale)))
    if (w, h) != im.size:
        im = im.resize((w, h), Image.BILINEAR)
    buf = io.BytesIO()
    im.save(buf, format="JPEG", quality=75)
    return buf.getvalue()


def _parse_json(text: str) -> Optional[Dict[str, object]]:
    s = text.strip()
    if s.startswith("```"):
        s = s.strip("`")
        if s.lower().startswith("json"):
            s = s[4:].strip()
    start, end = s.find("{"), s.rfind("}")
    if start < 0 or end <= start:
        return None
    raw = json.loads(s[start : end + 1])
    is_food = bool(raw.get("is_food", True))
    mt = str(raw.get("meal_type", "main_meal")).strip().lower()
    if mt not in _WEIGHTS:
        mt = "main_meal"
    return {"is_food": is_food, "meal_type": mt, "weight": _WEIGHTS[mt]}


def _call_sync(jpeg_bytes: bytes, timeout: float) -> Optional[Dict[str, object]]:
    provider = _provider()
    min_side = 288 if provider == "typesafe" else 0
    small_b64 = base64.b64encode(_shrink_jpeg(jpeg_bytes, min_side=min_side)).decode("ascii")
    if provider == "typesafe":
        url = os.environ.get("TYPESAFE_API_URL", "https://api.typesafe.ai/v1/systemone").strip()
        key = os.environ["TYPESAFE_API_KEY"].strip()
        model = os.environ.get("DECISION_MODEL", "jev-latest").strip() or "jev-latest"
        body = {
            "model": model,
            "state": {"photo": "meal-photo"},
            "assets": {
                "meal-photo": {"type": "image", "format": "jpeg", "data_base64": small_b64},
            },
            "questions": {
                "is_food": {
                    "type": "noul",
                    "instructions": (
                        "Does `photo` show real edible food or a meal "
                        "(not an empty plate, table, hands, face, wall, or non-food scene)?"
                    ),
                },
                "meal_type": {
                    "type": "choice",
                    "instructions": "What kind of eating occasion does `photo` show?",
                    "criteria": {
                        "main_meal": "A plated or bowled meal or main dish.",
                        "snack": "A single small food item or light snack (such as 1 egg, 1 pastry, or small fruit).",
                        "drink": "A beverage (coffee, tea, milk, juice, or soup) with no solid meal.",
                    },
                },
            },
        }
        req = urllib.request.Request(
            url,
            data=json.dumps(body).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "Authorization": f"Bearer {key}",
                "TypeSafe-Danger-Zone-Images": "true",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        answers = data.get("answers", {})
        noul = float(answers.get("is_food", {}).get("noul", 1.0))
        mt = str(answers.get("meal_type", {}).get("choice", "main_meal")).strip().lower()
        if mt not in _WEIGHTS:
            mt = "main_meal"
        return {
            "is_food": noul >= 0.5,
            "food_prob": round(noul, 4),
            "meal_type": mt,
            "weight": _WEIGHTS[mt],
            "provider": f"typesafe:{data.get('model', model)}",
        }

    if provider == "gemini":
        key = os.environ["GEMINI_API_KEY"]
        model = os.environ.get("DECISION_MODEL", "gemini-2.5-flash-lite")
        url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={key}"
        body = {
            "contents": [{"parts": [
                {"text": _PROMPT},
                {"inlineData": {"mimeType": "image/jpeg", "data": small_b64}},
            ]}],
            "generationConfig": {"responseMimeType": "application/json", "maxOutputTokens": 64, "temperature": 0.0},
        }
        req = urllib.request.Request(
            url, data=json.dumps(body).encode("utf-8"),
            headers={"Content-Type": "application/json"}, method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        text = data["candidates"][0]["content"]["parts"][0]["text"]
        out = _parse_json(text)
        if out is not None:
            out["provider"] = f"gemini:{model}"
        return out

    if provider == "openai_compat":
        url = os.environ["DECISION_API_URL"]
        key = os.environ["DECISION_API_KEY"]
        model = os.environ.get("DECISION_MODEL", "default")
        body = {
            "model": model,
            "temperature": 0.0,
            "max_tokens": 64,
            "messages": [{"role": "user", "content": [
                {"type": "text", "text": _PROMPT},
                {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{small_b64}"}},
            ]}],
        }
        req = urllib.request.Request(
            url, data=json.dumps(body).encode("utf-8"),
            headers={"Content-Type": "application/json", "Authorization": f"Bearer {key}"}, method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        text = data["choices"][0]["message"]["content"]
        out = _parse_json(text)
        if out is not None:
            out["provider"] = f"openai_compat:{model}"
        return out

    return None


async def classify_meal(jpeg_bytes: bytes, timeout: float = 1.2) -> Optional[Dict[str, object]]:
    """Run vision decision check within `timeout` seconds; returns None on unconfigured/timeout/error."""
    if not is_configured():
        return None
    try:
        return await asyncio.wait_for(asyncio.to_thread(_call_sync, jpeg_bytes, timeout), timeout=timeout)
    except Exception as exc:
        log.warning("decision layer fallback (%s): %s", type(exc).__name__, exc)
        return None
