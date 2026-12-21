"""
horn_round.py — one A/B round of horn parts over a fixed bass line.

    python horn_round.py <batch> <seed> [bass_batch bass_id]
"""
import json, os, random, shutil, sys, itertools
import horns as H

batch, seed = sys.argv[1], int(sys.argv[2])
bb, bi = (sys.argv[3], int(sys.argv[4])) if len(sys.argv) > 4 else ("round8", 10)
bass = {l["id"]: l for l in json.load(open(f"history/{bb}.json"))["lines"]}[bi]
rng = random.Random(seed)

cands = [H.make_part(rng, bass, H.FORMS[k % 4]) for k in range(800)]
for c in cands:
    c["score"] = H.rules_score(c, bass)
cands.sort(key=lambda c: -c["score"])
picked = []
for form in H.FORMS:                     # 2 per form, different tight voicings
    seen = set()
    for c in cands:
        g = c["genes"]
        if g["form"] == form and g["vtype"] not in seen:
            picked.append(c); seen.add(g["vtype"])
        if len(seen) == 2:
            break
rng.shuffle(picked)
# voicing twins: 4 of them re-voiced spread, everything else identical
twins = []
for k, c in enumerate(picked[:4]):
    t = H.revoice(c, bass, H.SPREAD[k % len(H.SPREAD)])
    t["score"] = H.rules_score(t, bass)
    t["twin_of"] = k
    twins.append(t)
allp = picked + twins
for i, c in enumerate(allp, 1):
    c["id"] = i
for t in twins:
    t["render_seed"] = picked[t["twin_of"]]["id"]
pairs = []
for t in twins:                          # tight vs spread, same part
    pr = [picked[t["twin_of"]]["id"] - 1, t["id"] - 1]
    rng.shuffle(pr)
    pairs.append(pr)
combos = [(i, j) for i, j in itertools.combinations(range(len(picked)), 2)
          if picked[i]["genes"]["form"] != picked[j]["genes"]["form"]]
rng.shuffle(combos)
uses = {i: 0 for i in range(len(picked))}
for i, j in combos:
    if uses[i] < 2 and uses[j] < 2:
        pairs.append([i, j]); uses[i] += 1; uses[j] += 1
    if len(pairs) == 12:
        break
rng.shuffle(pairs)
picked = allp

out = f"out_{batch}"
shutil.rmtree(out, ignore_errors=True)
os.makedirs(f"{out}/audio")
for c in picked:
    H.render_mix(c, bass, f"{out}/audio/{c['id']:02d}.mp3", seed=seed * 100 + c.get("render_seed", c["id"]))
lines = []
for c in picked:
    l = dict(bass, id=c["id"], name=f"Horns {c['id']}", horns=c["events"], genes=c["genes"],
             score=c["score"], wildcard=False, vote=0, tags=[])
    lines.append(l)
json.dump(dict(pool=len(cands), lines=lines, bass=f"{bb}-{bi:02d}"), open(f"{out}/lines.json", "w"))
json.dump(pairs, open(f"{out}/pairs.json", "w"))
for c in picked:
    g = c["genes"]
    print(c["id"], f"{g['form']:9} {g['vtype']:8} {'interlock' if g['interlock'] else 'with bass':9} "
          f"turn {g['turnaround']:8} stabs/bar {g['stabs_per_bar']} swell {g['swell']}" + (f"  (twin of {picked[c['twin_of']]['id']})" if 'twin_of' in c else ''))
print(pairs)
