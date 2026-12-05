"""Import the FoodCal "thai_food_segment_final" set (Roboflow Universe, CC BY 4.0) into the SAM review pipeline.

The export holds 3 augmented copies (flip / rotate +-15 / shear) of each training photo, all stretched to
640x640 and histogram-equalised. This keeps one copy per photo (the least rotated), turns the polygons into
a class mask in our codes, and writes datasets_cache/thai_sam/fc_*.jpg + fc_*_poly.png + list3.json.
`sam_label.py prepare list3.json` then uses the polygons to propose a class for each SAM region.

    python training/foodcal_import.py
"""

from __future__ import annotations

import json
import os
import random
import re

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "datasets_cache", "foodcal")
WORK = os.path.join(ROOT, "datasets_cache", "thai_sam")

# FoodCal category -> our code. Dish-level blobs (noodles, som tam, "food") give no group information.
CAT = {"rice": "R", "boiled egg": "E", "fried egg": "E", "omelet": "E",
       "kha moo": "P", "khao mun gai": "P", "larb": "P", "moo daeng": "P", "moo kra tiem": "P"}
CODES = {"b": 0, "R": 1, "S": 2, "P": 3, "E": 4, "T": 5, "V": 6, "F": 7, "M": 8, "W": 9, "L": 10, "X": 255}
DISH_OF = {"kha moo": "StewedPorkLeg", "khao mun gai": "KaoManGai", "moo daeng": "KaoMooDang",
           "moo kra tiem": "KhaoMooTodGratiem", "larb": "LarbMoo", "pad cee eew": "PadSeeEw",
           "pad thai": "PadThai", "rad nha": "RadNa", "somtam": "Somtam"}
DUP = 0.35  # L1 histogram distance under which two images with the same file stem are one photo


def thumb(im: Image.Image) -> np.ndarray:
    """Colour histogram of the centre (flip/rotation/shear barely change it, unlike a thumbnail)."""
    a = np.asarray(im.convert("RGB").resize((96, 96), Image.BILINEAR))[16:80, 16:80] // 32
    h = np.bincount((a[..., 0] * 64 + a[..., 1] * 8 + a[..., 2]).ravel(), minlength=512).astype(np.float32)
    return h / h.sum()


def black_border(im: Image.Image) -> float:
    """Rotation and shear fill the corners with black; less black = closer to the original photo."""
    a = np.asarray(im.convert("L"))
    edge = np.concatenate([a[:8].ravel(), a[-8:].ravel(), a[:, :8].ravel(), a[:, -8:].ravel()])
    return float((edge < 8).mean())


def poly_mask(anns, cats, h, w) -> np.ndarray:
    """Polygons -> class codes; 254 = unannotated. Larger polygons first so small ones (egg on rice) win."""
    lab = Image.new("L", (w, h), 254)
    d = ImageDraw.Draw(lab)
    for a in sorted(anns, key=lambda a: -a["area"]):
        name = cats[a["category_id"]]
        val = CODES[CAT[name]] if name in CAT else 253  # 253 = food, group unknown
        for seg in a["segmentation"]:
            if len(seg) >= 6:
                d.polygon(list(zip(seg[0::2], seg[1::2])), fill=val)
    return np.asarray(lab)


def main() -> None:
    cand = []
    for split in ("train", "valid", "test"):
        j = json.load(open(os.path.join(SRC, split, "_annotations.coco.json"), encoding="utf-8"))
        cats = {c["id"]: c["name"] for c in j["categories"]}
        by_img: dict = {}
        for a in j["annotations"]:
            by_img.setdefault(a["image_id"], []).append(a)
        for i in j["images"]:
            anns = by_img.get(i["id"], [])
            if not anns:
                continue
            path = os.path.join(SRC, split, i["file_name"])
            im = Image.open(path).convert("RGB")
            names = sorted({cats[a["category_id"]] for a in anns})
            cand.append({"path": path, "split": split, "anns": anns, "cats": cats, "names": names,
                         "base": re.sub(r"_jpg\.rf\..*", "", i["file_name"]),
                         "t": thumb(im), "border": black_border(im), "h": i["height"], "w": i["width"]})
    # Cluster copies of one photo (flip-invariant thumbnail distance), keep the least rotated one.
    # Unaugmented valid/test copies are preferred over augmented train copies.
    cand.sort(key=lambda c: (c["split"] == "train", c["border"]))
    kept: list = []
    for c in cand:
        if any(k["base"] == c["base"] and np.abs(k["t"] - c["t"]).sum() < DUP for k in kept):
            continue
        kept.append(c)
    print(f"{len(cand)} exported images -> {len(kept)} distinct photos")

    rng = random.Random(7)
    rng.shuffle(kept)
    items = []
    for n, c in enumerate(kept, 1):
        iid = f"fc_{n:05d}"
        dish = next((DISH_OF[x] for x in c["names"] if x in DISH_OF), "RicePlate")
        Image.open(c["path"]).convert("RGB").save(os.path.join(WORK, f"{iid}.jpg"), quality=92)
        Image.fromarray(poly_mask(c["anns"], c["cats"], c["h"], c["w"])).save(os.path.join(WORK, f"{iid}_poly.png"))
        items.append({"id": iid, "path": f"{iid}.jpg", "dish": dish, "foodcal": c["names"], "split": "train",
                      "src": os.path.basename(c["path"])})
    # A third of each rice-plate dish becomes test images for everyday dishes (reviewed by hand).
    for dish in ("StewedPorkLeg", "KaoManGai", "KaoMooDang", "KhaoMooTodGratiem"):
        plates = [it for it in items if it["dish"] == dish]
        for it in plates[: round(len(plates) / 3)]:
            it["split"] = "test"
    json.dump(items, open(os.path.join(WORK, "list3.json"), "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    from collections import Counter
    print("dishes:", Counter(it["dish"] for it in items))
    print("split:", Counter(it["split"] for it in items))


if __name__ == "__main__":
    main()
