# grüvr: a macOS app spec

A native macOS app (Swift, SwiftUI) for funk grooves. The user enters a chord progression
beat by beat, then regenerates the **bass**, **horns** and **drums** separately until each
part sounds right, hears it through the Mac's built-in instruments, and exports MIDI.

The musical rules below come from about 200 blind listening judgments by the user over 11
bass rounds, 5 controlled twin tests, 2 horn rounds and 1 drum round. They are the point of
the app: **follow them exactly, and treat the constants as tuned values, not suggestions.**
The Python in `reference/` is the working implementation they came from. Port it; don't
redesign it.

---

## 1. What the user does

1. **Set up:** tempo (default 100 BPM), swing (default 0%), length in bars (default 8; any
   multiple of 4 up to 32), key name (for display only). Songs are mocked up in sections,
   and 8 bars is the ideal section size. 4/4 only for now.
2. **Enter chords** on a bar grid, chord-name style (`G`, `Cm`, `Dm7`). Each bar shows 4
   beat cells, and a chord lasts until the next chord, so a blank bar keeps the chord before
   it. Typing `Cm7` in bar 1 beat 1 and `F7` in bar 1 beat 3 means two chords in bar 1; the
   chord can change on any beat. Chord entry is keyboard-first: tab between cells, type a symbol, see it parsed or
   flagged right away.
3. **Generate.** Each part (Bass, Horns, Drums) has a 🔄 **Refresh** button that makes a new
   take of that part only and leaves the others untouched. Also, per part:
   - **Back / Forward** through that part's previous takes, to recover a good one after a
     bad refresh. Keep at least the last 50.
   - **Lock**, so "Refresh all" skips it.
   - **Mute / Solo.**
   - A **style** menu where relevant (Bass: Any / Sparse / Fingerstyle / Slap / Chromatic.
     Horns: Any / Stabs / Call-and-response / Chords + punch, plus a **voicing** menu: Any /
     Close / Cluster / Close 9, §5.2. Drums: Any / Tight / 16th hats /
     Ghost notes / Half-time / Four on the floor / Sparse, §6.1).
4. **Listen:** play and stop, loop on, and a playhead across a piano roll with one lane per
   part.
5. **Export:** a type-1 Standard MIDI File with tempo and chord-symbol markers and 3 tracks
   (Bass on ch 1, Horns on ch 2 with three voices, Drums on ch 10), as one file or one file
   per part. Also save and open projects as JSON (chords, settings, and each part's seed
   and history).

**Determinism:** every take comes from a `(part, seed, chords, settings)` tuple and is fully
reproducible. A project stores seeds, not notes, plus the notes as a cache.

---

## 2. Architecture

- **SwiftUI app with a pure `GruvrEngine` Swift package.** The package has no UI and no audio
  and is fully unit-tested. It holds `ChordParser`, `Harmony`, `BassGenerator`,
  `HornGenerator`, `DrumGenerator`, `Scoring` and `MIDIWriter`.
- **Seeded RNG:** use one explicit seeded generator (for example SplitMix64), never
  `SystemRandomNumberGenerator`, so takes are reproducible. Ports don't need to match
  Python's random sequence. They need to match its **statistics** (§7).
- **Playback:** `AVAudioEngine` with three `AVAudioUnitSampler`s, all loading macOS's
  built-in General MIDI bank
  `/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls`.
  - Bass: GM program 33, Electric Bass (finger). Slap style uses 36, Slap Bass 1.
  - Horns: trumpet (56) on the top voice, alto sax (65) in the middle, trombone (57) on the
    bottom. Use one sampler per horn voice, or three channels.
  - Drums: the percussion bank (bank MSB `0x78`). Kick 36, snare 38, closed hat 42, open hat
    46.
  - Schedule with an `AVAudioSequencer` built from the same MIDI data that gets exported,
    so what you hear is what you export.
- **Time grid:** 16th notes. Positions are `(bar, slot)` with slots 0–15, and the harmony is
  looked up per 16th. Swing delays odd 16ths by `swing × one 16th` in both playback and
  export.

---

## 3. Harmony input

- **Chord parser:** root `C C# Db … B`, then a quality. Map every quality onto the generator's
  two families plus scale and voicing data:

  | Typed | Family | Scale (semitones from root) | Chord tones |
  |---|---|---|---|
  | `m7`, `m9`, `m11`, `m6`, `m` | min | 0 2 3 5 7 9 10 (Dorian) | 0 3 7 10 |
  | `7`, `9`, `13`, `7sus4`, plain triad | dom | 0 2 4 5 7 9 10 (Mixolydian) | 0 4 7 10 |
  | `maj7`, `maj9`, `6` | dom-like, with major 7 | 0 2 4 5 7 9 11 | 0 4 7 11 |
  | `m7b5`, `dim` | min-like | 0 1 3 5 6 8 10 (Locrian) | 0 3 6 10 |

  Python only models `min` and `dom`. For new qualities, swap in the scale and chord tones
  above wherever Python uses `scale_for(q)` and `DEGREES[q]`. Keep the voicing shapes
  (§5.2), using the quality's own 3rd and 7th.

  Decided by Jason (2026-12-21):
  - **Major 7, bass:** the bass avoids the 7th. Neither 7th is in its degree weights, and a
    motif's 7th that lands on a major-7 chord becomes the 6th. (Scale runs in a turnaround
    may still pass through it.)
  - **Major 7, horns:** get the 7th in. Voicings stack in thirds from the triad.
  - **m7b5:** a motif's 5th becomes the flat 5th, and its 6th the flat 6th.

  Reject anything else with an inline error. Slash chords: treat `C7/E` as C7 (the bass
  ignores the slash for now).
- **Harmony at a moment** = the chord in effect at that 16th. A chord *change* is any 16th
  where the chord differs from the previous 16th's.

---

## 4. Bass generator (port of `reference/funkbass.py`)

The line is built in 4-bar phrases. In a longer song, each phrase is generated as below,
and later phrases reuse the motif with variation. Generate 600 candidates, score them
(§4.9), and keep the best. For "Refresh", sample from the top 10% weighted by score rather
than always taking #1, so successive refreshes differ. (In the engine, each candidate's
weight is its score minus the lowest score in that top 10%, plus 1.)

**Sections longer than 4 bars** (8 is the usual size): one motif and one lay-back move
(§4.4) for the whole section, so the groove recurs. The section is a 4-bar riff played
again in each phrase; how far it strays is the variation setting (§4.10). Turnarounds run
into the next phrase's first root and wrap from the last phrase back to the first. Scoring
(§4.9) uses the same terms per bar.

### 4.10 Repetition and the variation setting (Jason, 2026-12-21)

The first takes varied too much to establish a groove: "a real riff or groove … requires
repetition on one or a few dimensions." So the parts repeat a **4-bar riff**, and a
**variation** setting from 0.0 to 1.0 says how far they stray. The default is **0.2**
(tight). At 1.0 the bass is the Python reference's `build_line` exactly, and the parity and
calibration tests run there.

`variation` is the probability of each departure from the riff:
- **Bar 2** is a variation of the motif (§4.5), or else the motif again.
- **A later riff** draws its own bar 2, or else repeats the first riff's.
- **A riff ending mid-section** gets a turnaround fill, or else plays the motif through with
  a lead-in. The **last bar of the section always has a fill**.
- **A repeated note re-decides its third** (the 75% major third over a dom chord, §4.5), or
  else keeps the first decision, so the riff keeps its colour.
- **Horns:** a stab bar draws a new rhythm, or else repeats the first stab bar of its riff;
  a later riff repeats the first riff's rhythm for that bar.

Drum fills (§6) only come where the bass has a fill. Lead-ins and chromatic approaches
(§4.6) still apply at every bar without a fill.

### 4.1 Styles (probabilities per style)

| Style | density d | ghost g | octave pop | approach | legato | sampling weight |
|---|---|---|---|---|---|---|
| sparse | 0.65 | 0.28 | 0.25 | 0.4 | 0.10 | 0.61 |
| finger | 0.85 | 0.22 | 0.10 | 0.6 | 0.12 | 0.71 |
| slap | 0.85 | 0.30 | 0.30 | 0.5 | 0.05 | 0.43 |
| chromatic | 0.95 | 0.22 | 0.15 | 0.9 | 0.10 | 0.60 |

The first five columns are `STYLES` in `reference/funkbass.py`. The **sampling weights** are
`STYLE_W` in the same file. They are final values, so use them as written:
- Sparse, finger and slap are Laplace-smoothed like-rates from the rated rounds (originally
  in `taste.json`).
- Chromatic was raised from 0.31 to 0.60, because its early losses turned out to be about
  busyness (§8).

When the user picks a style in the menu, use that style. "Any" samples by these weights.

### 4.2 Rhythm cell (one bar)

Onset probability for each 16th = `SLOT_W[s] × d`, with slot 0 forced on:

```
SLOT_W = [0.98, 0.30, 0.45, 0.42, 0.18, 0.42, 0.62, 0.35, 0.22, 0.45, 0.55, 0.35, 0.30, 0.42, 0.50, 0.55]
```

Resample until the onset count is in range: 3–6 for sparse, 4–7 for the others.

These weights encode four tested results:
- Little on the downbeat of 2: the "and" of 2 beat beat 2 in a twin test.
- The "e"s are up and the "a"s before beats are down: notes laid behind the beat beat notes
  pushed ahead of it.
- Beat 3 is fairly empty.
- The one is always there.

### 4.3 Pitches: voice-led motif

- Slot 0 is the chord root.
- An "and" slot (`s % 4 == 2`) becomes an octave pop (+12) with the style's pop probability.
- Other off-beats become ghost notes (muted, no pitch) with probability `g`.
- Everything else draws a degree (semitones from the root) from these weights, multiplied by
  a voice-leading weight on the interval from the previous pitched degree:

  ```
  dom: {0:3, 12:0.9, 10:2.5, 7:1.4, -5:0.8, 4:2.2, 3:0.8, 9:1.2, 5:0.8, 2:0.7}
  min: {0:3, 12:0.9, 10:2.5, 7:1.4, -5:0.8, 3:2.7, 5:1.3, 9:0.9, 2:0.7}
  near(|interval|) = {0:0.5, 1:1.6, 2:1.8, 3:1.6, 4:1.4, 5:1.0, 7:0.9, 12:0.35}, other 0.6
  ```

  Root, 5th and octave are kept low on purpose ("too heavy with 5ths/octaves"). Steps and
  thirds are favoured ("syncopation must connect").
- Add extra ghost notes in empty off-beats next to a note, with probability `0.6g`.
- **Durations:** staccato by default. Legato won 0 of 4 twin tests.
  - With the style's legato probability, hold to the next onset, at most 4 16ths.
  - Otherwise pick from `[1,1,1,2]`, clipped to the gap to the next note.
  - Ghost notes are always 1.

### 4.4 Lay-back move (tested: late beat early 3–0; lines without it went 0–5)

With probability 0.6, pick 1–2 pitched motif notes on even slots 2–12 (weights `[1,1,2]`),
where the following 16th is free. Move each one a 16th **later** and shorten it by 1. Record
`lateShifts` on the take. This is a motif-level change, so it recurs in every bar.

### 4.5 Bars of a phrase

- **Bars 1 and 3:** the motif.
- **Bar 2:** a variation of 1–2 changes: re-pick a degree (50%), drop a note (25%), or turn a
  note into a ghost (25%).
- **Bar 4:** the motif up to slot 7, then the turnaround (§4.7).
- Transpose each bar to its harmony. If the chord changes mid-bar, notes from that 16th on
  use the new chord.
- **Third correction:** a min-family motif over a dom-family chord takes the major 3rd (75%),
  and the reverse always.
- **Register:** roots sit at MIDI 28–39 (E1 to D#2). Fold pitches into 28–55.

### 4.6 Connection rules

- **Lead-ins:** each phrase bar's last pitched note at slot ≥12 moves to within ±1–2
  semitones of the next bar's downbeat root (70%). If there's no note there, add one at slot
  14 or 15 (60%).
- **Chromatic approach:** before a chord *change*, the last pitched note at slot ≥12 becomes
  the next root ±1, with the style's approach probability. As in Python, this only happens
  at a barline, and only when the root changes (Em7 to E7 gets none). Jason confirmed this
  on 2026-12-21.

### 4.7 Turnaround (bar 4, beats 3–4: sparse groove, busier fill)

- Pick 4–6 onsets (weights `[4,5,5,6]`): slots 13, 14 and 15 always, plus random ones from
  8–12.
- Fill type: run up, run down, enclosure (scale walk, then target+1, target−1) or chromatic
  run.
- Target = the next phrase's first root, sometimes an octave up (30%). Raise it an octave if
  a run up or enclosure would go below MIDI 38. Lower it an octave if a run down would go
  above MIDI 44.
- Scale runs end a half step from the target.

### 4.8 Turned off by test

- **3-against-4 in the middle of a phrase went 0–5** ("untenable"). Leave it out. A later
  experiment could try a single dotted-8th figure leading into the turnaround.

### 4.9 Scoring (rank candidates; port `score()` exactly)

These terms are in addition to the base terms in `reference/funkbass.py`.

- **Syncopation (Longuet-Higgins & Lee per bar):** `+1.2·min(lhl, 3.75) − 2.0·max(0, lhl − 4.0)`.
  Syncopation is "the main thing", but past about 4 it reads as busy: in round 9 the less
  syncopated line won 7 of 8.
- `+0.8·lateShifts − 0.4·earlyShifts`
- **Keep this octave-jump term.** Across the user's generated pair rounds, the line with fewer
  octave jumps won 25 of 31. Thumbs votes showed no effect, which is why an older note said
  octave jumps "don't matter". That note was wrong and has been corrected.
- `−0.8·max(0, pitched notes per bar before the turnaround − 5.5)`
- `+0.2·min(ghosts per bar, 3)`
- `−2.0·max(0, mean pitched duration in 16ths − 1.3)`
- Harmony and connection:
  - `−6·max(0, rootShare − 0.45)`
  - `−4·octaveJumpShare`
  - `−1.5·max(0, 2 − non-root pitch classes per bar)`
  - `+4·stepwiseShare`
  - `+2·leadInShare`
  - `−1.0·danglingOffbeatsPerBar`
  - `−1.0` if the phrase has no chord change

The metrical weights for LHL, and every feature, are defined in `reference/features.py`.

---

## 5. Horn generator (port of `reference/horns.py`)

Three voices: trombone (bottom), alto sax (middle), trumpet (top). The section plays one
chord at a time.

### 5.1 Forms (weights from the user's picks)

| Form | What | Weight | Record |
|---|---|---|---|
| stabs | stabs only | 1.0 | 5–0 |
| call | held chords in bars 1 and 3, stabs in 2 and 4 | 0.9 | 4–1 |
| pad_punch | a held chord cut off by one stab at slots 10–12 | 0.5 | 2–3 |
| pads | held chords throughout | 0.15 | 1–4 and 0–5 |

### 5.2 Voicings: tight only (beat spread 4–0)

These are templates of semitones from the root, bottom to top, with all three horns within
about a 5th:

```
min: close [3,7,10]   cluster [10,14,15]   close9 [7,10,14]
dom: close [4,7,10]   cluster [9,10,16]    close9 [7,10,14]
```

- Pick an octave so the top voice falls in the take's band: (67–74), (70–77) or (72–79).
- From chord to chord, take the placement with the smallest top-voice move.
- A take picks its voicing at random unless the user has chosen one. Choosing one changes the
  pitches and keeps the rhythm.

### 5.3 Hard rules (the user stated these; never break them)

1. **A chord never starts before its harmony change.** No anticipations. Early starts lost
   every pair.
2. **No stab after slot 12** (the "and" of 4) in any bar. Late hits "felt like mistakes".
3. **Turnaround:** the bass fill is busy, so the horns rest, play one hit at slot 8 or 10, or
   play two hits at 8 and 10 a scale step apart. "Both sections going nuts" is wrong.

### 5.4 Stab placement

- Weights are `SLOT_W` for slots 1–12.
- The stab always **offsets the bass**: multiply by 0.25 where the bass has an onset, so it
  fills a bass gap. On **emphasis** takes (50%), one stab per bar instead lands on a pitched
  bass note, picked by `SLOT_W`, so the section sometimes hits with the bass. (Jason,
  2026-12-21: "they should offset the bass, landing in emphasis sometimes." This replaces
  Python's 40% of takes that hit with the bass throughout.)
- The three horns always play in rhythmic unison: each event is one chord for the section.
- `laidBack` (50% of takes) multiplies the "e"s by 1.6.
- 1–3 stabs per bar (weights `[1,2,2,3]`), at least 2 slots apart.
- **Stab length:** 1 16th, or sometimes 2.

### 5.4a Engine notes (2026-12-21)

- **Chords on any beat:** every horn event takes the voicing of the chord at its start, held
  chords split at each change, and nothing starts in the two 16ths before a change or sounds
  across one (rule 1).
- **Turnaround "none" rests.** Python kept playing the normal pattern through beats 3–4 of
  bar 4 when its turnaround gene was "none"; rule 3 says the horns rest there, so they do.
  Python also let a pad_punch stab move to slot 10–12 inside that bar; the engine re-checks
  after the move.
- **Longer sections:** genes are chosen once per part; "bars 1 and 3" and "bar 4" in the
  forms mean those bars of each 4-bar phrase.
- **MIDI:** one channel can hold one instrument, so the three voices are three tracks:
  Trumpet on channel 2, Alto Sax on 3, Trombone on 4.

### 5.5 Rendering hints (MIDI)

- Stabs: velocity about 110, note length 80% of the slot.
- Held chords: velocity about 70, or a CC11 swell from 45 to 90 when `swell` is set. Hold
  until one 16th before the next event.

---

## 6. Drums (tested defaults, `default_drums()` in `reference/funkbass.py`)

- **Kick:** the one, plus up to two of the bass's onsets per bar from slots 3, 6, 7, 10, 11
  and 14. It locks with the bass.
- **Snare:** 2 and 4, **dead on time**. A 30 ms laid-back snare lost 2–0, unlike the bass.
  **No ghost notes** (they lost 2–0, "too much snare").
- **Hats:** closed 8ths, with the downbeats accented. 8ths vs 16ths made no difference.
- **Open hat on the "and" of 4** (slot 14). It won 2–0.
- Not much room reverb. That only matters for the built-in synth.

In the engine, refresh keeps the tested accent (beats loud) half the time and otherwise
picks backbeat, off-beat or even accents. It plays one or two of the available kick slots,
picks them at random, and reuses that choice in each bar with the same bass onsets. It adds
the bar-4 fill at a phrase end 15% of the time: snare on 12–15, no open hat in that bar.

"Refresh drums" varies, in decreasing order:
- the kick's extra hits (from the bass's onsets)
- the hat accent pattern
- a fill in bar 4 at phrase ends (snare at 12, 13, 14 and 15, rarely)

**Keep the defaults above as the starting point.**

### 6.1 Drum styles (Jason, 2026-12-21: "make up some options … use your best judgement")

Only **Tight** came from the listening tests: it is the pattern above, unchanged, and the
first drum take under **Any** or Tight is the tested default exactly. The others are made up
and untested by ear. Two of them bring back what the drum round turned down (ghost notes,
16th hats), as options, not defaults. Every style keeps the kick on the one, the backbeat,
the 15% fill only where the bass fills, and hats that drop out under the fill's roll.

| Style | Kick | Snare | Hats |
|---|---|---|---|
| Tight | the one + 1–2 bass onsets | 2 and 4 | closed 8ths, open on the "and" of 4 |
| 16th hats | as Tight | 2 and 4 | closed 16ths (in-between 16ths at velocity 50), open on the "and" of 4 |
| Ghost notes | as Tight | 2 and 4, plus 2–3 ghosts (velocity 40) from slots 3, 7, 9, 11, 15, the same every bar | as Tight |
| Half-time | as Tight | beat 3 only | as Tight |
| Four on the floor | every beat | 2 and 4 | closed on the beats, open on every "and" |
| Sparse | the one + at most 1 bass onset | 2 and 4 | closed quarters, no open hat |

**Any** picks Tight with weight 3 and each other style with weight 1. A style's first take
(`standard`) uses downbeat accents, the first bass onsets for the kick, no fill, and ghosts on
7 and 15.

---

## 7. Tests

- **Unit tests** for each hard rule as a property over 1,000 seeded takes. Some examples:
  - no horn event starts in the 16ths before a harmony change
  - no horn stab at slot 13 or later
  - every bass take has slot 0 of each bar pitched
  - every bass pitch is in 28–55
  - snare only at 4 and 12
- **Calibration tests** compare the Swift generator's statistics to the **`targets`** block in
  `fixtures/calibration.json`. That's the **top quarter of candidates after scoring**, which
  is what the app actually plays. The Python generator's 10th percentile, median and 90th
  percentile are given there, and the medians must match within ±15%.
  - `bass_all_candidates` (before scoring) is context only. Use it to check the raw generator
    before the scorer is ported, never as the pass/fail target.
  - Key bass medians in `targets.bass`:
    - pitched notes per bar before the turnaround: 4.6
    - ghosts per bar: 1.75
    - mean note length: 1.14 16ths
    - LHL syncopation: 3.75
    - root/5th share: 0.42
    - stepwise share: 0.67
    - share of takes with late shifts: 0.48
    - share with a note on beat 2: 0.12
    - style mix: sparse 0.36, chromatic 0.25, finger 0.23, slap 0.16
  - `targets.horns` gives the form shares (stabs 0.39, call 0.35, pad_punch 0.20, pads 0.06),
    stabs per bar, and the hard rules.
- `fixtures/examples.json` has generated bass lines and horn parts to check the
  representation and the MIDI writer against.
- **MIDI round-trip:** write, parse back, and compare notes and timings.

---

## 8. Known open questions (don't tune these blindly)

- **Chromatic style:** early rounds disliked it, but that turned out to be busyness. Once
  lines got sparser, chromatic lines went 3–0 and 2–0. Its weight is now 0.60 (done; see
  §4.1). Watch whether the user keeps liking chromatic lines with the GM bass.
- **Horn stabs with the bass vs. in its gaps:** decided 2026-12-21: offset the bass, with
  occasional emphasis hits (§5.4). Not yet tested by ear.
- **The variation default (0.2)** and its rules (§4.10) are untested by ear.
- **Bar-4 3-against-4 figure leading into the turnaround:** untested idea.
- **The judgments were made through crude synth sounds.** With the GM instruments,
  articulation and density may land a little differently. A future "rate this take"
  thumb in the app could keep the learning going (see `reference/model.py`).

## 9. Milestones

1. `GruvrEngine` package: chord parser, harmony grid, bass generator plus scoring, with unit
   and calibration tests passing.
2. MIDI writer plus export. Write a CLI that prints a take and writes `.mid`, to check by ear
   in Logic.
3. Horn and drum generators with their tests.
4. SwiftUI app: chord grid, three part panels (refresh, back, forward, lock, mute, solo,
   style), piano roll, playback through `AVAudioUnitSampler` and the GM DLS.
5. Project save and open, export dialog, keyboard shortcuts (space for play, B, H and D to
   refresh each part).
