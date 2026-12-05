# Labelling guide: KinWhy AI Thai food (batch 2)

You are the second reviewer for the food-segmentation training data. A model has already split each photo into
numbered regions and guessed a class for each one. Your job is to **check every region against the photo and
correct the class where it is wrong**, writing your decisions to one JSON file.

## Your task in one paragraph

Label the 250 images `g2_00001` … `g2_00250`. For each id, open the contact sheet
`datasets_cache/thai_sam/sheets/<id>.jpg`, compare the two panels, and add one entry to
**`training/thai_labels_gemini.json`**. Save after every 10 images. When you are unsure whether you did an image
right, render your final mask (see "Check your work") and look at it. Do not stop early: all 250 ids.

**Write only to `training/thai_labels_gemini.json`.** Do not open, read or edit `training/thai_labels.json`,
`datasets_cache/thai_sam/calib_map.json`, `list.json` or `list2.json`. Some batch-2 photos are hidden
calibration copies used to measure label quality; reading those files would spoil the measurement.

## What a contact sheet shows

Each sheet is 1290 px wide:

- **Left panel (x 0-640):** the original photo.
- **Right panel (x 650-1290, y starting at 24):** the same photo, coloured by the guessed class, with white
  borders between regions. Each region carries a label like **`12P`** = region number 12, guessed class P.
- The title line names the image id and the dish (THFOOD-50 dish name). Use the dish name as a hint, never as
  proof: label what you see.

Region colours: rice/starch/sweets yellow-orange, protein red, egg yellow, tofu/beans purple, vegetable green,
fruit pink, mixed dish brown, liquid blue, background dark grey, uncertain mid grey.

## Class codes

| Code | Class | Put here | Not here |
|---|---|---|---|
| `b` | background | plate, bowl, table, cutlery, cloth, text/watermarks, chopsticks, empty shells | |
| `R` | rice | steamed/jasmine rice, sticky rice, the rice of congee (โจ๊ก) and rice soup (ข้าวต้ม), garlic/fried-rice grains, khao man rice | noodles |
| `S` | other starch | all noodles (rice noodles, egg noodles, glass noodles วุ้นเส้น, pad-thai noodles, khanom jeen), bread, potato, corn, pastry, fried dough, crispy noodle nests | |
| `P` | animal protein | pork (incl. minced pork in kaprao/kua kling/larb), chicken, beef, duck, fish, shrimp, squid, shellfish meat, fish cake, meatballs, sausages, whole dumplings (เกี๊ยว/ขนมจีบ) | eggs, tofu |
| `E` | egg | fried egg, boiled/stewed egg, omelette, son-in-law eggs, steamed egg, salted egg | |
| `T` | plant protein | tofu (all kinds), beans, peanuts, cashews | |
| `V` | vegetable | all vegetables and herbs, mushrooms, chilies, cucumber, cabbage, lettuce, bean sprouts, green papaya in som tam, morning glory, onion, garlic cloves | lime |
| `F` | fruit | lime/lemon wedges, mango, any fruit | |
| `M` | mixed dish | only a region where several food groups are mashed together so finely that they cannot be separated | anything you can separate |
| `W` | sweets | desserts, cakes, sweet toppings | |
| `L` | liquid | soup broth, curry sauce/gravy, coconut curry liquid, drinks | dipping sauce in a side cup (use `X`) |
| `X` | uncertain | you cannot tell what it is; sauce smeared over food; dipping sauces; shadows/reflections; a region that covers two different things and cannot be split | |

Rules that settle common doubts:

1. **Label what is visible.** Rice under a pile of pork is not labelled; only the visible pixels count.
2. **Minced pork is protein, not rice**, even when it looks grainy. This is the model's most common mistake.
3. **Congee/rice soup:** the porridge itself is `R`; toppings get their own class; thin clear broth is `L`.
4. **Noodle soups:** noodles `S`, broth `L`, meat/balls `P`, greens `V`. If noodles and broth are blended so you
   cannot tell, use `X`.
5. **Curry (massaman, green curry):** the liquid is `L`; chunks of meat `P`; potato `S`; vegetables `V`.
6. **Stir-fries (e.g. clams with chili paste):** shellfish meat *and* its shell when it holds meat are `P`
   (empty shells `b`); basil and chilies `V`; the oily sauce pooled on the plate is `X`, not `L`.
7. **When in doubt, `X`.** An uncertain pixel teaches the model nothing; a wrong one teaches it the wrong thing.
8. Prefer fixing classes over leaving the guess: the guess is wrong often.

## JSON format

`training/thai_labels_gemini.json` is one object keyed by image id. An entry lists **only what you change**;
regions you do not mention keep the guessed class.

```json
{
  "g2_00001": {},
  "g2_00002": {"5": "P", "12": "E", "rest": "X"},
  "g2_00003": {"map": {"R": "P"}, "7": "R"},
  "g2_00004": {"boxes": [[700, 120, 900, 300, "V", "S"]]},
  "g2_00005": {"skip": true}
}
```

| Key | Meaning |
|---|---|
| `"12": "P"` | region 12 is protein |
| `{}` | every guess on this image is correct |
| `"map": {"R": "P"}` | every region guessed `R` becomes `P` (then single-region keys still override) |
| `"rest": "X"` | pixels inside no region (thin gaps between regions) get this class; default keeps the model's per-pixel guess where it was confident |
| `"boxes": [[x0, y0, x1, y1, "V"]]` | paint a rectangle with class V. Coordinates are **sheet pixels of the right panel**: x from 650 to 1290, y from 24 down |
| `"boxes": [[x0, y0, x1, y1, "V", "S"]]` | same, but only repaint pixels that are currently `S` inside the box (for a region that wrongly merged two foods) |
| `"7": "v3"` | inside region 7 use the model's own per-pixel labels (for a region that covers both food and plate) |
| `"skip": true` | do not use this image (not a photo of the dish, collage, text-only, heavily edited) |

Order of application: guessed classes → `map` → single regions → `boxes`.

## Worked examples (from batch 1)

- Kaprao with fried egg, guesses mostly right except some pork read as rice:
  `{"2":"E","58":"E","40":"E","39":"E","27":"P","17":"P","7":"P","43":"P","28":"P","29":"P","48":"P","49":"P","34":"P","10":"P","19":"V"}`
- Congee with pork balls and egg:
  `{"1":"R","14":"R","6":"P","3":"P","11":"P","9":"P","7":"E","4":"E","15":"E","16":"E","12":"E"}`
- Grilled squid, model called the squid vegetable; real greens fixed back, a garnish strip boxed:
  `{"map":{"V":"P"},"6":"V","22":"V","20":"V","34":"V","28":"X","21":"X","10":"X","30":"V","44":"V","boxes":[[1065,150,1120,400,"V"]]}`
- Pad thai where one region mixed noodles with sprouts and tofu:
  `{"boxes":[[700,30,1060,215,"V","S"],[840,215,1080,420,"T","S"]]}`
- Larb: keep the model's per-pixel labels in region 1, then turn the uncertain area into pork:
  `{"1":"v3","boxes":[[700,130,1230,500,"P","X"]]}`

## Check your work

Render the final masks for any ids (two images per output file):

```bash
LABELS_FILE=training/thai_labels_gemini.json python training/sam_label.py check g2_00001 g2_00002
```

The result is `datasets_cache/thai_sam/check/g2_00001.jpg`: photo on the left, final classes on the right with a
letter on each piece. If a piece is wrong, fix the entry and render again. On Windows PowerShell set the variable
first: `$env:LABELS_FILE="training/thai_labels_gemini.json"` then run the command without the prefix.

## Quality bar

Aim for every food pixel you are confident about to have the right class. Speed matters less than correctness:
about 1-2 minutes per image is normal. When finished, report how many images you labelled, how many you skipped,
and which dishes were hardest.

## Batch 3: FoodCal photos (`fc_*` ids)

These photos come from another dataset where people already outlined rice, egg and meat by hand. The
guessed classes on these sheets come from those outlines, not from a model, so they are usually right
for rice (`R`), egg (`E`) and meat (`P`). What is left for you:

- **Grey regions (`X`)** are pieces nobody outlined: side vegetables (cucumber, greens, herbs → `V`),
  soup bowls (`L`), dipping sauce (`X`), plate/table (`b`), and whole noodle or som tam dishes. Give every
  grey region the class you can see.
- **Check the edges**: an outline sometimes spills onto the plate or misses part of the rice. Fix those regions.
- **Noodle dishes** (ผัดซีอิ๊ว, ผัดไทย, ราดหน้า): noodles `S`, meat/egg/tofu their own class, greens `V`,
  gravy of rad na `L`. **Som tam:** papaya and vegetables `V`, peanuts `T`, dried shrimp `P`, tomatoes `V`.
- Photos were stretched to a square and contrast-boosted by the source; that is expected, do not skip for it.

Write the entries into `training/thai_labels_gemini.json`; the ids are in `training/fc_ids.txt`, in order. TEST ids are the most important: label every
region carefully. `g4_` ids are THFOOD photos with model guesses, labelled exactly like batch 2.
