# GrooveEngine

The grüvr engine: chord parsing, harmony, the bass generator and scoring, and
MIDI export. No UI or audio. See `../SPEC.md`.

## Audition takes in Logic

```bash
swift run -c release groove "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7" --takes 8 --bpm 100
```

That writes 8 takes to `groove-takes/`, one per seed, and prints each one: the bass as a
grid (a note name where a note starts, `x` for a ghost note, `-` while a note is held, `.`
for silence), then the horns (`S` a stab, `P` a held chord starting, `=` held) and the drum
choices. To get a take back, pass its seed: `--seed 42`. `--horns` and `--drums` pick or
turn off those parts. `--drum-style` picks a drum style (`tight`, the tested pattern, is the
default; `any` picks one per take), and `--variation` sets how far takes stray from the
4-bar riff. See `groove --help` for the rest.

Tracks in each file: a conductor track (tempo, 4/4, a marker at every chord change); Bass on
channel 1 (GM finger bass, or slap bass for the slap style); Trombone, Alto Sax and Trumpet
on channels 4, 3 and 2; Drums on channel 10.

Chords: bars split by `|`, 4/4. A blank bar keeps the chord before it. One chord fills
the bar, two land on beats 1 and 3, and four give each beat, with `.` to hold.

## Tests

```bash
swift test
```

- `ScoreParityTests` and `SongMIDITests.matchesPythonWriteMidi` check the port against
  output from the Python reference. To regenerate their fixtures (needs numpy and scipy):
  `python3 Tools/make_score_fixture.py` and `python3 Tools/make_midi_fixture.py`.
- `CalibrationTests` compares the generator's statistics with `../fixtures/calibration.json`.
