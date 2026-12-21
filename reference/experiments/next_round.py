"""
next_round.py — one A/B round of new lines picked by the model.

    python next_round.py <batch> <seed> "<progression>" [n_lines] [n_pairs]

Writes out_<batch>/ with lines.json, pairs.json, audio/, and meta.json holding the
model's predictions frozen before any votes.
"""
import json, os, shutil, subprocess, sys
import funkbass as fb
from model import Model

batch, seed, prog = sys.argv[1], int(sys.argv[2]), sys.argv[3]
n_lines = int(sys.argv[4]) if len(sys.argv) > 4 else 12
n_pairs = int(sys.argv[5]) if len(sys.argv) > 5 else 12

mdl = Model.from_json(json.load(open("model.json")))
taste = json.load(open("taste.json"))
lines, _ = fb.generate(n_lines, seed=seed, taste=taste, strength=0, model=mdl, prog=prog)
for l in lines:
    l.update(source="new", vote=0, tags=[])
pairs = [list(p) for p in mdl.choose_pairs(lines, n_pairs)]

out = f"out_{batch}"
shutil.rmtree(out, ignore_errors=True)
os.makedirs(f"{out}/audio")
for l in lines:
    wav = f"{out}/audio/{l['id']:02d}.wav"
    fb.render(l, wav, seed=seed * 100 + l["id"])
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", wav[:-4] + ".mp3"], check=True)
    os.remove(wav)
json.dump(dict(pool=0, lines=lines), open(f"{out}/lines.json", "w"))
json.dump(pairs, open(f"{out}/pairs.json", "w"))
json.dump(dict(predictions={l["id"]: round(mdl.prob(l), 3) for l in lines}), open(f"{out}/meta.json", "w"), indent=1)
for l in lines:
    print(l["id"], f"{l['style']:9} {l['fill']:13} late {l['late_shifts']}  3:4 bars {l['hemiola_bars']}  "
                   f"p(like) {mdl.prob(l):.2f}{'  wildcard' if l['wildcard'] else ''}")
print("pairs", pairs)
