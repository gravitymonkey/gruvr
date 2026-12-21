"""Learn a taste model from rated batches in history/*.json -> taste.json.

Small-data approach: per-feature standardized effect size (liked minus disliked),
shrunk toward zero by sample size; Laplace-smoothed like-rates per style, fill,
tempo and swing that bias what the generator tries.
"""
import glob, json, sys
import numpy as np
from features import features

rated = []
for f in sorted(glob.glob("history/*.json")):
    if f.endswith("pairs.json"):
        continue
    rated += [l for l in json.load(open(f))["lines"] if l.get("vote")]
n = len(rated)
F = [features(l) for l in rated]
y = np.array([l["vote"] for l in rated])
keys = [k for k in F[0] if k not in ("bpm", "swing")]
X = np.array([[f[k] for k in keys] for f in F])
mu, sd = X.mean(0), X.std(0) + 1e-9
Z = (X - mu) / sd
shrink = n / (n + 12)
w = {k: float((Z[y > 0, i].mean() - Z[y < 0, i].mean()) * shrink) if (y > 0).any() and (y < 0).any() else 0.0
     for i, k in enumerate(keys)}

def rates(field):
    out = {}
    for l in rated:
        v = l[field] if not isinstance(l[field], list) else str(l[field])
        a = out.setdefault(str(v), [1, 2])  # Laplace prior: 1 like in 2
        a[0] += l["vote"] > 0
        a[1] += 1
    return {k: a / b for k, (a, b) in out.items()}

taste = dict(n=n, weights=w, mu=dict(zip(keys, mu.tolist())), sd=dict(zip(keys, sd.tolist())),
             style=rates("style"), fill=rates("fill"), bpm=rates("bpm"), swing=rates("swing"))
if "--style-only" in sys.argv:   # note-level weights didn't replicate across rounds
    taste["weights"] = {k: 0.0 for k in taste["weights"]}
    for f in ("fill", "bpm", "swing"):
        taste[f] = {}
json.dump(taste, open("taste.json", "w"), indent=1)
if __name__ == "__main__":
    print(f"{n} rated lines")
    for k, v in sorted(w.items(), key=lambda kv: -abs(kv[1])):
        print(f"  {k:18} {v:+.2f}")
    for f in ("style", "fill", "bpm", "swing"):
        print(f"  {f}: " + ", ".join(f"{k} {v:.2f}" for k, v in sorted(taste[f].items())))
