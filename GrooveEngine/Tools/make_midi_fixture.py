"""Writes Tests/GrooveEngineTests/Resources/python_midi/: bass lines from fixtures/examples.json
written by the Python reference's write_midi, plus manifest.json with each line and its
tempo and swing, so the Swift MIDI writer can be checked note for note.

    python3 Tools/make_midi_fixture.py     (run from GrooveEngine/; needs numpy, scipy)
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "reference"))
import funkbass as fb

examples = json.load(open(os.path.join(HERE, "..", "..", "fixtures", "examples.json")))["bass_examples"]
out_dir = os.path.join(HERE, "..", "Tests", "GrooveEngineTests", "Resources", "python_midi")
os.makedirs(out_dir, exist_ok=True)
manifest = []
for i, ex in enumerate(examples):
    line = dict(ex, bpm=[92, 100, 108, 112][i % 4], swing=[0.0, 0.04, 0.08, 0.12][i % 4])
    name = f"{i:02d}.mid"
    fb.write_midi(line, os.path.join(out_dir, name), loops=2)
    manifest.append(dict(file=name, bpm=line["bpm"], swing=line["swing"], style=line["style"],
                         fill=line["fill"], late_shifts=line["late_shifts"], notes=line["notes"]))
json.dump(manifest, open(os.path.join(out_dir, "manifest.json"), "w"), indent=0)
print(f"wrote {len(manifest)} files to {os.path.relpath(out_dir)}")
