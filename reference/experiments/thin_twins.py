"""
thin_twins.py — controlled A/B test on busyness: the same line with 1-2 notes per bar
taken out (ghost notes first, then the weakest-placed real notes; never the one, never
the turnaround). Everything else identical.
"""
import json, os, random, subprocess, shutil
import funkbass as fb
from features import METRIC

rng = random.Random(11)
SOURCES = [("round10", 3), ("round10", 6), ("round10", 7), ("round10", 11),
           ("round9", 7), ("round9", 4), ("round9", 5), ("round9", 6)]
hist = {b: {l["id"]: l for l in json.load(open(f"history/{b}.json"))["lines"]} for b in ("round9", "round10")}


def thin(line, per_bar):
    t = json.loads(json.dumps(line))
    drop = set()
    for b in range(4):
        cand = [n for n in t["notes"] if n["bar"] == b and n["slot"] != 0 and not (b == 3 and n["slot"] >= 8)]
        cand.sort(key=lambda n: (n["kind"] != "ghost", METRIC[n["slot"]]))   # ghosts, then weakest spots
        for n in cand[:per_bar]:
            drop.add((n["bar"], n["slot"]))
    t["notes"] = [n for n in t["notes"] if (n["bar"], n["slot"]) not in drop]
    for i, n in enumerate(t["notes"]):   # let the remaining notes ring into the space
        t0 = n["bar"] * 16 + n["slot"]
        nt = (t["notes"][i + 1]["bar"] * 16 + t["notes"][i + 1]["slot"]) if i + 1 < len(t["notes"]) else 64
        if n["kind"] != "ghost":
            n["dur"] = max(n["dur"], min(nt - t0, 3))
    return t


lines, pairs, meta = [], [], []
for k, (b, i) in enumerate(SOURCES):
    orig = dict(json.loads(json.dumps(hist[b][i])), version="original")
    th = dict(thin(orig, 1 if k % 2 == 0 else 2), version=f"thinner (-{1 if k % 2 == 0 else 2}/bar)")
    pr = [orig, th]
    rng.shuffle(pr)
    for v in pr:
        v.update(id=len(lines) + 1, source=f"{b}-{i:02d}", name=f"{hist[b][i]['name']} ({v['version']})",
                 wildcard=False, vote=0, tags=[])
        lines.append(v)
    pairs.append([len(lines) - 2, len(lines) - 1])
    meta.append(dict(pair=k + 1, source=f"{b}-{i:02d}", a=pr[0]["version"], b=pr[1]["version"],
                     notes=(len(pr[0]["notes"]), len(pr[1]["notes"]))))

shutil.rmtree("out_thin", ignore_errors=True)
os.makedirs("out_thin/audio")
for v in lines:
    wav = f"out_thin/audio/{v['id']:02d}.wav"
    b, i = v["source"].split("-")
    fb.render(v, wav, seed=hash((b, i)) % 10000)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", wav[:-4] + ".mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open("out_thin/lines.json", "w"))
json.dump(pairs, open("out_thin/pairs.json", "w"))
json.dump(meta, open("out_thin/meta.json", "w"), indent=1)
for m in meta:
    print(m)
