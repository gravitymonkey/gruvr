"""
round7.py — one A/B round mixing two things:
  * 8 pairs from 12 new lines, generated with the current rules and picked by the model
  * 4 twin pairs testing "implied metric modulation": the same line, with bars 1-3
    re-timed to a dotted-quarter (3-against-4) cycle that realigns at the turnaround
"""
import json, os, random, subprocess, shutil
import funkbass as fb
from model import Model

rng = random.Random(77)
mdl = Model.from_json(json.load(open("model.json")))
taste = json.load(open("taste.json"))

# ---- 12 new lines, one progression, model-picked
new, _ = fb.generate(12, seed=13, taste=taste, strength=0, model=mdl, prog="Em7 | A7 | Dm7 | G7")
for l in new:
    l["source"] = "new"
pairs_new = mdl.choose_pairs(new, 8)


# ---- 3-against-4 twins
def hemiola(line):
    """Bars 1-3 re-timed to notes every 6 sixteenths (dotted quarters): 3 beats against 4,
    cycling a 3-note cell from the original, realigning on the bar-4 downbeat."""
    t = json.loads(json.dumps(line))
    first = [n for n in t["notes"] if n["bar"] == 0 and n["kind"] != "ghost"]
    cell = [(n["pitch"] - n["root"]) for n in first[:3]] or [0, 7, 10]
    while len(cell) < 3:
        cell.append(cell[-1])
    roots = {b: next(n["root"] for n in t["notes"] if n["bar"] == b) for b in range(4)}
    keep = [n for n in t["notes"] if n["bar"] == 3]
    out = []
    for k, g in enumerate(range(0, 48, 6)):
        bar, slot = divmod(g, 16)
        p = roots[bar] + cell[k % 3]
        while p > 55:
            p -= 12
        while p < 28:
            p += 12
        out.append(dict(bar=bar, slot=slot, kind="note", pitch=p, dur=3, root=roots[bar]))
        if rng.random() < 0.5:  # a ghost in the gap keeps the 16ths moving
            gb, gs = divmod(g + 3, 16)
            out.append(dict(bar=gb, slot=gs, kind="ghost", pitch=None, dur=1, root=roots[gb]))
    t["notes"] = sorted(out + keep, key=lambda n: (n["bar"], n["slot"]))
    t["late_shifts"] = t["early_shifts"] = 0
    return t


hist = {b: {l["id"]: l for l in json.load(open(f"history/{b}.json"))["lines"]} for b in ("seed11", "seed12")}
SOURCES = [("seed12", 10), ("seed12", 5), ("seed12", 11), ("seed11", 8)]
twins, pairs_twin, meta = [], [], []
for b, i in SOURCES:
    orig = dict(json.loads(json.dumps(hist[b][i])), version="original")
    h = dict(hemiola(orig), version="3-against-4")
    pr = [orig, h]
    rng.shuffle(pr)
    for v in pr:
        v.update(source=f"{b}-{i:02d}", name=f"{hist[b][i]['name']} ({v['version']})", wildcard=False, vote=0, tags=[])
    twins += pr
    meta.append(dict(source=f"{b}-{i:02d}", a=pr[0]["version"], b=pr[1]["version"]))

# ---- one batch: new lines first, then twins; pairs interleaved
lines = new + twins
for k, l in enumerate(lines):
    l["id"] = k + 1
pairs = [list(p) for p in pairs_new] + [[12 + 2 * k, 13 + 2 * k] for k in range(4)]
order = list(range(len(pairs)))
rng.shuffle(order)
pairs = [pairs[k] for k in order]

shutil.rmtree("out_r7", ignore_errors=True)
os.makedirs("out_r7/audio")
for l in lines:
    wav = f"out_r7/audio/{l['id']:02d}.wav"
    seed = l["id"] if l["source"] == "new" else int(l["source"].split("-")[0][4:]) * 100 + int(l["source"].split("-")[1])
    fb.render(l, wav, seed=seed)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", wav[:-4] + ".mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open("out_r7/lines.json", "w"))
json.dump(pairs, open("out_r7/pairs.json", "w"))
json.dump(dict(twins=meta, predictions={l["id"]: round(mdl.prob(l), 3) for l in lines}), open("out_r7/meta.json", "w"), indent=1)
for l in new:
    print(l["id"], l["style"], l["fill"], "late", l["late_shifts"], "p(like) %.2f" % mdl.prob(l))
print("pairs", pairs)
