# Listening-round tooling (not needed for the port)

These scripts and state files ran the A/B listening rounds that produced the rules in
SPEC.md. They're kept so the reference code runs as-is and the history can be reproduced.

- `model.json`: the fitted Bayesian taste model (`../model.py`). It picked wildcards and
  pairs. It doesn't rank lines.
- `taste.json`: style like-rates. The final values are `STYLE_W` in `../funkbass.py`.
- `next_round.py`, `round7.py`, `horn_round.py`: build a generated round.
- `twin_test.py` (beat 2), `sync_twins.py` (push vs pull), `thin_twins.py` (busyness),
  `artic_twins.py` (pitches, staccato), `drum_twins.py`: one-variable twin tests.
- `learn.py`: style rates. `build_page.py`: the listening pages.

Run them from this folder with `../` on `PYTHONPATH`: `PYTHONPATH=.. python next_round.py ...`.
They expect a `history/` folder alongside, so copy `../../history` here first.
