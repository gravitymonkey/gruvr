# grüvr

A native macOS app (Swift, SwiftUI) that generates funk bass, horn and drum parts over
user-entered chords, with refresh per part, playback through macOS's built-in General MIDI
instruments, and MIDI export.

- **Read `SPEC.md` first.** It's the source of truth. Its musical rules and constants came
  from blind listening tests by the user (Jason). Keep them exact, and ask before changing
  any musical behaviour.
- `reference/` holds the working Python implementation (`funkbass.py`, `horns.py`,
  `features.py`, `model.py`). Port its behaviour. Don't copy its rendering or synth code:
  the app uses `AVAudioUnitSampler` with the GM DLS instead.
- `fixtures/calibration.json` holds the statistical targets the Swift generators must hit
  (SPEC §7). `fixtures/examples.json` holds sample takes.
- `history/` is the raw rating data. It's context only and not needed to build.
- `reference/experiments/` holds the scripts and state files that ran the listening rounds
  (`model.json`, `taste.json`, the twin-test builders, the round builders). They're there
  for completeness, so the reference code runs as-is. **None of it is needed for the
  port.** The engine needs only `funkbass.py`, `horns.py` and `features.py`.

## Working agreements

- Put the engine in a Swift package (`GrooveEngine`) with no UI or audio dependencies,
  fully unit-tested. Build the app on top of it.
- Use a seeded RNG everywhere, so every take is reproducible from its seed.
- Follow the milestone order in SPEC §9. Start with the engine and its tests. Then a CLI
  that writes `.mid` files, so takes can be auditioned in Logic before any UI exists.
- Jason prototypes quickly, then wants proper structure and tests. Favour small, tested
  steps over a big first drop.
