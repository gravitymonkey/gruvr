"""
twin_test.py — controlled A/B test: is a note on beat 2 the problem?

Takes liked lines that have a note on beat 2 and makes a twin of each where that
note is removed (a rest) or moved to the "and" of 2. Everything else (other notes,
tempo, swing, drums, the random detail in the render) is identical, so a pick
between the two can only be about beat 2.
"""
import glob, json, os, random, subprocess
import funkbass as fb

rng = random.Random(42)
liked = []
for f in glob.glob("history/seed*.json"):
    d = json.load(open(f))
    for l in d["lines"]:
        on2 = [n for n in l["notes"] if n["slot"] == 4 and n["kind"] != "ghost"]
        if l.get("vote", 0) > 0 and len({n["bar"] for n in on2}) >= 2:
            liked.append((d["batch"], l))
# newest generator first, then fill from older rounds
liked.sort(key=lambda bl: -int(bl[0][4:]))
pick = liked[:8]
rng.shuffle(pick)


def twin(line, how):
    t = json.loads(json.dumps(line))
    notes = t["notes"]
    occupied = {(n["bar"], n["slot"]) for n in notes}
    out = []
    for n in notes:
        if n["slot"] == 4 and n["kind"] != "ghost":
            if how == "moved" and (n["bar"], 6) not in occupied and (n["bar"], 5) not in occupied:
                n = dict(n, slot=6, dur=min(n["dur"], 2))
            else:
                continue  # removed: leave the 2 empty
        out.append(n)
    out.sort(key=lambda n: (n["bar"], n["slot"]))
    for i, n in enumerate(out):  # keep durations inside the gap to the next note
        t0 = n["bar"] * 16 + n["slot"]
        nt = (out[i + 1]["bar"] * 16 + out[i + 1]["slot"]) if i + 1 < len(out) else 64
        n["dur"] = max(1, min(n["dur"], nt - t0))
    t["notes"] = out
    return t


os.makedirs("out_twin/audio", exist_ok=True)
lines, pairs, meta = [], [], []
for k, (batch, orig) in enumerate(pick):
    how = "removed" if k % 2 == 0 else "moved"
    a = dict(orig, version="original")
    b = dict(twin(orig, how), version=how)
    pair = [a, b]
    rng.shuffle(pair)                       # original isn't always on the same side
    for v in pair:
        v.update(id=len(lines) + 1, name=f"{orig['name']} ({v['version']})", wildcard=False,
                 source=f"{batch}-{orig['id']:02d}")
        lines.append(v)
    pairs.append([len(lines) - 2, len(lines) - 1])
    meta.append(dict(pair=k + 1, source=f"{batch}-{orig['id']:02d}", name=orig["name"], twin=how,
                     a=pair[0]["version"], b=pair[1]["version"]))

for v in lines:
    stem = f"{v['id']:02d}"
    wav = f"out_twin/audio/{stem}.wav"
    fb.render(v, wav, seed=int(v["source"].split("-")[0][4:]) * 100 + int(v["source"].split("-")[1]))
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k",
                    f"out_twin/audio/{stem}.mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open("out_twin/lines.json", "w"))
json.dump(pairs, open("out_twin/pairs.json", "w"))
json.dump(meta, open("out_twin/meta.json", "w"), indent=1)
for m in meta:
    print(m)
