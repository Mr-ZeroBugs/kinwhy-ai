"""Linear probe: does v5 already know which THFOOD-50 dish a photo is?
Pooled last-stage features (mean+max, as the food head sees them) -> logistic regression.
Compares v5 with the ADE20K-pretrained B2 it started from."""
import io, json, os, random, sys
import numpy as np, pyarrow.parquet as pq, torch
from PIL import Image, ImageFile
ImageFile.LOAD_TRUNCATED_IMAGES = True
ROOT = r"C:\Users\hutao\Desktop\Couple websites\ai-food-5groups"
sys.path.insert(0, os.path.join(ROOT, "training"))
import train_segformer_v3 as T
from relabel_thai import THFOOD_DISHES as D

W = os.path.join(ROOT, "datasets_cache", "thai_sam")
used = {(i["shard"], i["row"]) for f in ("list.json", "list2.json", "list4.json")
        for i in json.load(open(os.path.join(W, f))) if "shard" in i}
pool = {c: [] for c in range(len(D))}
for s in range(4):
    for r, l in enumerate(pq.read_table(os.path.join(ROOT, f"datasets_cache/thfood50_train_{s}.parquet"), columns=["label"])["label"].to_pylist()):
        if (s, r) not in used:
            pool[l].append((s, r))
rng = random.Random(0)
pick = {}
for c, v in pool.items():
    rng.shuffle(v)
    for k, sr in enumerate(v[:80]):
        pick[sr] = (c, "train" if k < 50 else "test")
print("images", len(pick))

imgs = []
for s in range(4):
    t = pq.read_table(os.path.join(ROOT, f"datasets_cache/thfood50_train_{s}.parquet"))
    rows = [r for (ss, r) in pick if ss == s]
    col = t.column("image")
    for r in rows:
        b = col[r].as_py()["bytes"]
        imgs.append((Image.open(io.BytesIO(b)).convert("RGB"), *pick[(s, r)]))

dev = torch.device("cuda")
def feats(ckpt):
    m = T.build_model()
    if ckpt:
        m.load_state_dict(torch.load(ckpt, map_location="cpu", weights_only=True))
    m.to(dev).eval()
    out = []
    with torch.no_grad(), torch.amp.autocast("cuda"):
        for im, _, _ in imgs:
            pv, _, _ = T.preprocess(T._resize_max(im), None, False, random.Random(0))
            o = m.segformer(pixel_values=torch.from_numpy(pv[None]).to(dev), output_hidden_states=True)
            f = o.hidden_states[-1].float()
            out.append(torch.cat([f.mean((2, 3)), f.amax((2, 3))], 1)[0].cpu().numpy())
    return np.stack(out)

from sklearn.linear_model import LogisticRegression
from sklearn.preprocessing import StandardScaler
y = np.array([c for _, c, _ in imgs]); tr = np.array([s == "train" for _, _, s in imgs])
for name, ck in (("ADE B2 (before food training)", None), ("v5", os.path.join(ROOT, "models", "segformer_b2_v5.pt"))):
    X = feats(ck)
    sc = StandardScaler().fit(X[tr])
    clf = LogisticRegression(max_iter=3000, C=0.5).fit(sc.transform(X[tr]), y[tr])
    p = clf.predict(sc.transform(X[~tr]))
    acc = (p == y[~tr]).mean()
    per = {D[c]: round(float((p[y[~tr] == c] == c).mean()) * 100) for c in range(len(D))}
    focus = {k: per[k] for k in ("PhatKaphrao", "KaoManGai", "KhaoMokGai", "Joke", "HoyLaiPrikPao", "KaoMooDang", "KhaoMooTodGratiem")}
    print(f"{name}: top-1 {acc*100:.1f}%  focus {focus}", flush=True)
    worst = sorted(per.items(), key=lambda x: x[1])[:6]
    print("   worst", worst, flush=True)
