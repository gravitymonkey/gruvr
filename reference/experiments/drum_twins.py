"""
drum_twins.py — one-variable drum tests over a fixed bass line and horn part.

Base: Stank Bounce (bass, unbeaten) + the horn part that went 3-0 in horn round 2.
Each pair changes one drum element; everything else (including every random detail of
the bass and horn render) is identical. Each element is tested twice, against two
different backgrounds, so one result can't hinge on a single context.
"""
import json, os, random, shutil, copy
import horns as H
import funkbass as fb
fb.DRUM_LEVEL = 0.7          # drums forward: this round is about them
H.HORN_LEVEL = 0.32

rng = random.Random(41)
bass = {l["id"]: l for l in json.load(open("history/round8.json"))["lines"]}[10]
horn = {l["id"]: l for l in json.load(open("history/h2.json"))["lines"]}[1]
part = dict(genes=horn["genes"], events=horn["horns"])

on = {(n["bar"], n["slot"]) for n in bass["notes"] if n["kind"] != "ghost"}


def kick_lock():
    """kick doubles the bass: the one, plus up to two bass onsets per bar"""
    out = []
    for b in range(4):
        hits = [s for s in (3, 6, 7, 10, 11, 14) if (b, s) in on][:2]
        out.append([0] + hits)
    return out


def kick_gaps():
    """kick answers the bass: the one, plus up to two spots where the bass rests"""
    out = []
    for b in range(4):
        hits = [s for s in (7, 10, 6, 11, 3) if (b, s) not in on and (b, s - 1) not in on][:2]
        out.append(sorted([0] + hits))
    return out


BASE_A = dict(kick=[[0, 7, 10]] * 4, hats="8", open_hat=False, ghosts=False, snare_late_ms=0)
BASE_B = dict(kick=[[0, 7, 10]] * 4, hats="16", open_hat=False, ghosts=True, snare_late_ms=0)
TESTS = [
    ("kick", "locks with bass", dict(kick=kick_lock()), "in the bass's gaps", dict(kick=kick_gaps())),
    ("hats", "8th hats", dict(hats="8"), "16th hats", dict(hats="16")),
    ("open hat", "open hat on the and of 4", dict(open_hat=True), "no open hat", dict(open_hat=False)),
    ("ghosts", "snare ghost notes", dict(ghosts=True), "no ghost notes", dict(ghosts=False)),
    ("snare", "backbeat laid back 30 ms", dict(snare_late_ms=30), "backbeat on time", dict(snare_late_ms=0)),
]
plan = []
for test, la, va, lb, vb in TESTS:
    for base_name, base in (("A", BASE_A), ("B", BASE_B)):
        if test in ("hats", "ghosts") and base_name == "B":
            base = dict(BASE_A, hats="16" if test == "ghosts" else "8", ghosts=test == "hats")
        plan.append((test, base_name, dict(base, **va), la, dict(base, **vb), lb))
rng.shuffle(plan)
# all 10 pairs: each element twice

out = "out_d1b"
shutil.rmtree(out, ignore_errors=True)
os.makedirs(f"{out}/audio")
lines, pairs, meta = [], [], []
for k, (test, bn, da, la, db, lb) in enumerate(plan):
    pr = [(da, la), (db, lb)]
    rng.shuffle(pr)
    for spec, label in pr:
        l = copy.deepcopy(bass)
        l.update(id=len(lines) + 1, name=f"Drums: {label}", drums=spec, horns=part["events"],
                 test=test, version=label, background=bn, wildcard=False, vote=0, tags=[])
        H.render_mix(part, l, f"{out}/audio/{l['id']:02d}.mp3", seed=500 + k)
        lines.append(l)
    pairs.append([len(lines) - 2, len(lines) - 1])
    meta.append(dict(pair=k + 1, test=test, background=bn, a=pr[0][1], b=pr[1][1]))
json.dump(dict(pool=0, lines=lines), open(f"{out}/lines.json", "w"))
json.dump(pairs, open(f"{out}/pairs.json", "w"))
json.dump(meta, open(f"{out}/meta.json", "w"), indent=1)
for m in meta:
    print(m)
print("kick lock:", kick_lock(), " gaps:", kick_gaps())
