"""
sync_twins.py — controlled A/B test on the kind and amount of syncopation.

From lines you liked or that won their pairs, shift one or two recurring motif notes
by a 16th:
  pushed  = a 16th early (arrives ahead of its beat or "and", held through it)
  pulled  = a 16th late  (arrives behind it, leaving the stronger spot empty)
Pairs 1-4: pushed vs pulled (same notes moved the same distance, opposite directions)
Pairs 5-8: original vs more syncopated (one note pushed, another pulled)
Everything else, including the render's random detail, is identical within a pair.
"""
import json, os, random, subprocess
import funkbass as fb
from features import syncopation

rng = random.Random(7)
SOURCES = [("seed12", 10), ("seed12", 5), ("seed12", 11), ("seed12", 4), ("seed12", 9), ("seed12", 7),
           ("seed11", 1), ("seed11", 8), ("seed11", 3), ("seed11", 10), ("seed11", 11), ("seed11", 4)]
hist = {b: {l["id"]: l for l in json.load(open(f"history/{b}.json"))["lines"]} for b in ("seed11", "seed12")}


def positions(line):
    """8th-note motif positions (not the one, not the turnaround) with real notes in 2+ of bars 1-3."""
    out = []
    for p in (2, 4, 6, 8, 10, 12, 14):
        if sum(1 for n in line["notes"] if n["slot"] == p and n["kind"] != "ghost" and n["bar"] < 3) >= 2:
            out.append(p)
    return out


def shift(line, moves):
    """moves: {slot: -1 (push) or +1 (pull)} applied in every bar where it fits."""
    t = json.loads(json.dumps(line))
    for n in t["notes"]:
        d = moves.get(n["slot"])
        if not d or n["kind"] == "ghost" or (n["bar"] == 3 and n["slot"] >= 8):
            continue
        dest = n["slot"] + d
        if any(m is not n and m["bar"] == n["bar"] and m["slot"] == dest and m["kind"] != "ghost" for m in t["notes"]):
            continue
        t["notes"] = [m for m in t["notes"] if not (m["bar"] == n["bar"] and m["slot"] == dest)]  # drop a ghost there
        n["slot"] = dest
        n["dur"] = n["dur"] + 1 if d < 0 else max(1, n["dur"] - 1)   # a push is held through the beat
    t["notes"].sort(key=lambda n: (n["bar"], n["slot"]))
    for i, n in enumerate(t["notes"]):
        t0 = n["bar"] * 16 + n["slot"]
        nt = (t["notes"][i + 1]["bar"] * 16 + t["notes"][i + 1]["slot"]) if i + 1 < len(t["notes"]) else 64
        n["dur"] = max(1, min(n["dur"], nt - t0))
    return t


os.makedirs("out_sync/audio", exist_ok=True)
lines, pairs, meta = [], [], []
n_pp = n_more = 0
for b, i in SOURCES:
    if n_pp == 4 and b == "seed12":
        continue
    if n_more == 4:
        break
    k = 0 if n_pp < 4 and b == "seed12" else 4
    orig = hist[b][i]
    pos = positions(orig)
    if not pos:
        pos = [p for p in (2, 6, 10, 14) if any(n["slot"] == p and n["kind"] != "ghost" for n in orig["notes"])][:1] or [6]
    import itertools
    cands = [list(c) for r in (2, 1) for c in itertools.combinations(pos + [p for p in (2, 6, 10, 14) if p not in pos], r)]
    rng.shuffle(cands)
    cands.sort(key=lambda c: -sum(p in pos for p in c))        # prefer recurring motif notes
    key = lambda l: {(n["bar"], n["slot"], n["pitch"]) for n in l["notes"]}
    for chosen in cands:
        if k < 4:
            A = dict(shift(orig, {p: -1 for p in chosen}), version="pushed")
            B = dict(shift(orig, {p: +1 for p in chosen}), version="pulled")
            ok = len(key(A) ^ key(orig)) >= 4 and len(key(B) ^ key(orig)) >= 4 and len(key(A) ^ key(B)) >= 4
        else:
            mv = {chosen[0]: -1}
            if len(chosen) > 1:
                mv[chosen[1]] = +1
            A = dict(orig, version="original")
            B = dict(shift(orig, mv), version="more syncopated")
            ok = syncopation(B)["lhl"] >= syncopation(orig)["lhl"] + 0.5 and len(key(B) ^ key(orig)) >= 4
        if ok:
            break
    else:
        print(f"skipped {b}-{i}: no usable shift")
        continue
    if k < 4:
        n_pp += 1
    else:
        n_more += 1
    pair = [A, B]
    rng.shuffle(pair)
    for v in pair:
        v = json.loads(json.dumps(v))
        v.update(id=len(lines) + 1, name=f"{orig['name']} ({v['version']})", wildcard=False,
                 source=f"{b}-{i:02d}", vote=0, tags=[])
        v["sync"] = syncopation(v)
        lines.append(v)
    pairs.append([len(lines) - 2, len(lines) - 1])
    meta.append(dict(pair=len(pairs), source=f"{b}-{i:02d}", name=orig["name"], moved=chosen,
                     a=lines[-2]["version"], b=lines[-1]["version"],
                     lhl=(lines[-2]["sync"]["lhl"], lines[-1]["sync"]["lhl"])))

for v in lines:
    wav = f"out_sync/audio/{v['id']:02d}.wav"
    b, i = v["source"].split("-")
    fb.render(v, wav, seed=int(b[4:]) * 100 + int(i))
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", wav[:-4] + ".mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open("out_sync/lines.json", "w"))
json.dump(pairs, open("out_sync/pairs.json", "w"))
json.dump(meta, open("out_sync/meta.json", "w"), indent=1)
for m in meta:
    print(m)
