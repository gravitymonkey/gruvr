"""Writes Tests/GrooveEngineTests/Resources/score_parity.json: bass lines built by the Python
reference, with Python's features and score, so the Swift port can be checked term by term.

    python3 Tools/make_score_fixture.py     (run from GrooveEngine/; needs numpy, scipy)
"""
import json, os, random, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "reference"))
import funkbass as fb
from features import harmony_connect, shape, syncopation

rng = random.Random(2026)
styles = list(fb.STYLES)
lines = []
for i in range(300):
    p = i % len(fb.PROGRESSIONS)
    line = fb.build_line(rng, p, styles[i % len(styles)])
    lines.append(line)
examples = json.load(open(os.path.join(HERE, "..", "..", "fixtures", "examples.json")))["bass_examples"]
lines += [dict(e, early_shifts=0) for e in examples]

out = []
for l in lines:
    out.append(dict(
        style=l["style"], fill=l["fill"], late_shifts=l["late_shifts"], early_shifts=l.get("early_shifts", 0),
        notes=l["notes"], score=fb.score(l), shape=shape(l), harmony=harmony_connect(l),
        lhl=syncopation(l)["lhl"],
    ))
path = os.path.join(HERE, "..", "Tests", "GrooveEngineTests", "Resources", "score_parity.json")
json.dump(out, open(path, "w"), indent=0, default=float)
print(f"wrote {len(out)} lines to {os.path.relpath(path)}")
