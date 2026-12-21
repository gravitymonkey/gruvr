"""
artic_twins.py — two one-variable tests:
  pairs 1-4  pitch-to-ghost: one pitched note per bar becomes a ghost note (same rhythm,
             fewer pitches) vs the original. Is "busy" about pitches?
  pairs 5-8  staccato vs legato: the same notes and rhythm, every pitched note short
             (a 16th) vs held to the next note (up to a dotted 8th).
"""
import json, os, random, subprocess, shutil
import funkbass as fb
from features import METRIC

rng = random.Random(21)
pool = {}
for b in ("round9", "round10"):
    for l in json.load(open(f"history/{b}.json"))["lines"]:
        pool[f"{b}-{l['id']:02d}"] = l
SRC_GHOST = ["round10-03", "round10-06", "round10-07", "round9-07"]
SRC_ARTIC = ["round10-11", "round9-04", "round9-05", "round10-02"]


def gap(notes, i):
    t0 = notes[i]["bar"] * 16 + notes[i]["slot"]
    nt = (notes[i + 1]["bar"] * 16 + notes[i + 1]["slot"]) if i + 1 < len(notes) else 64
    return nt - t0


def pitch_to_ghost(line):
    t = json.loads(json.dumps(line))
    for b in range(4):
        cand = [n for n in t["notes"] if n["bar"] == b and n["kind"] != "ghost" and n["slot"] != 0
                and not (b == 3 and n["slot"] >= 8)]
        if cand:
            n = min(cand, key=lambda n: METRIC[n["slot"]])      # the weakest-placed pitched note
            n.update(kind="ghost", pitch=None, dur=1)
    return t


def articulate(line, legato):
    t = json.loads(json.dumps(line))
    for i, n in enumerate(t["notes"]):
        if n["kind"] != "ghost":
            n["dur"] = min(gap(t["notes"], i), 3) if legato else 1
    return t


lines, pairs, meta = [], [], []
def add(src, A, B, kind):
    pr = [A, B]
    rng.shuffle(pr)
    for v in pr:
        v.update(id=len(lines) + 1, source=src, name=f"{pool[src]['name']} ({v['version']})",
                 wildcard=False, vote=0, tags=[])
        lines.append(v)
    pairs.append([len(lines) - 2, len(lines) - 1])
    meta.append(dict(pair=len(pairs), test=kind, source=src, a=pr[0]["version"], b=pr[1]["version"]))

for s in SRC_GHOST:
    o = json.loads(json.dumps(pool[s]))
    add(s, dict(o, version="original"), dict(pitch_to_ghost(o), version="fewer pitches"), "pitch-to-ghost")
for s in SRC_ARTIC:
    o = json.loads(json.dumps(pool[s]))
    add(s, dict(articulate(o, False), version="staccato"), dict(articulate(o, True), version="legato"), "articulation")

order = list(range(len(pairs)))
rng.shuffle(order)
pairs = [pairs[k] for k in order]
meta = [dict(meta[k], pair=n + 1) for n, k in enumerate(order)]

shutil.rmtree("out_artic", ignore_errors=True)
os.makedirs("out_artic/audio")
for v in lines:
    wav = f"out_artic/audio/{v['id']:02d}.wav"
    seed = sum(map(ord, v["source"]))          # same render detail for both versions of a line
    fb.render(v, wav, seed=seed)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", wav[:-4] + ".mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open("out_artic/lines.json", "w"))
json.dump(pairs, open("out_artic/pairs.json", "w"))
json.dump(meta, open("out_artic/meta.json", "w"), indent=1)
for m in meta:
    print(m)
