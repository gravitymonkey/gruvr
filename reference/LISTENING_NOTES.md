# Funk bass generator, tuned by ear

A rule-based funk bass line generator, tuned over 11 generated rounds and 5 one-variable
twin tests (59 thumbs votes, about 100 blind A/B picks). Paused 2026-12-20.

## What the listening taught us (strongest first)

1. **Short, percussive notes.** Staccato beat legato 4-0 in a clean twin test.
2. **Syncopation is the main thing, but only up to a sweet spot.** In round 6 the more
   syncopated line won 9 of 11 pairs. Past roughly 4 per bar (Longuet-Higgins & Lee score)
   it reads as busy: in round 9 the less syncopated line won 7 of 8.
3. **Laid back, not pushed.** Recurring notes moved a 16th late beat a 16th early 3-0.
   Lines with no late notes went 0-5 in round 7.
4. **The and-of-2 over the downbeat of 2.** Moving the note won 3-1 and removing it lost 3-1.
5. **Chord changes, stepwise motion, fewer roots and 5ths, lead-ins to each downbeat.**
6. **Sparse groove, busier turnaround** (a 4-6 note run into the one).
7. **3-against-4 works as an occasional whole-phrase device.** Dropped into bars 2-3 it went
   0-5 ("untenable"), so it's off by default (`HEMIOLA_P`).
8. **What doesn't matter:** the and-of-4 vs the last 16th of 4, swing, tempo.
   *Correction (2026-12-20):* octave jumps were listed here by mistake. That came from
   the thumbs votes, where they showed no effect. In the A/B pairs, the line with fewer
   octave jumps won 25 of 31, so the scoring penalty (`-4 x octave-jump share`) stays.
   The dislike of chromatic lines in early rounds was really busyness: once lines got
   sparser, chromatic ones won.

## Files

- `funkbass.py`: the generator. Rhythm cell, motif, variation, lead-ins, turnaround,
  the lay-back move, scoring rules, MIDI writer and synth renderer.
- `features.py`: measurements of a line: syncopation, push/pull, harmony, density, articulation.
- `model.py`: Bayesian logistic model (thumbs plus Bradley-Terry pairs, Laplace posterior,
  priors from the rules). It picks wildcards and informative pairs. Ranking uses the rules,
  which beat or tied the model on held-out pair rounds, though the model called 10 of 12
  in round 11.
- `next_round.py`, `twin_test.py`, `sync_twins.py`, `thin_twins.py`, `artic_twins.py`:
  scripts that build a round.
- `history/`: every rated line with its notes, plus `pairs.json` with every A/B pick.
- `best_midi/`: the 11 lines that won all their pairs (2-0 or 3-0).

## Run

    python funkbass.py --seed 20 --taste taste.json --model model.json --prog "Em7 | A7" --out out
    python model.py fit     # refit after adding rounds to history/
    python model.py eval    # leave-one-round-out check

## Next, when it resumes

- Real bass samples instead of the plucked-string synth. Articulation matters a lot to this
  listener, and the synth renders it crudely.
- 3-against-4 as a single dotted-eighth figure leading into the turnaround.
- Guitar riffs: generate in tab space (hand positions), not pitch space.

## Horns (3-part: trumpet, alto sax, trombone)

`horns.py` builds parts over a fixed bass line; `horn_round.py` builds an A/B round.
Two rounds so far, over "Stank Bounce" (round 8, line 10):

1. **No chord starts before its change.** Early entries lost every pair (0-2, 0-2) and drew
   five notes.
2. **No hits after the "and" of 4.** Very late hits "felt like mistakes".
3. **Simple turnaround when the bass fill is busy.** Rest, one hit, or two hits a step
   apart, by the "and" of 3.
4. **Tight voicings.** All three horns within about a 5th beat spread voicings 4-0 in twins.
5. **Stab-led parts.** Stabs only went 5-0, call-and-response 4-1, chords cut by a stab 2-3,
   held chords 1-4. The generator now favours them in that order.

## Drums (one-variable tests under Stank Bounce + the 3-0 horn part)

- Backbeat dead on time beat laid back 30 ms (2-0). Unlike the bass, the snare shouldn't drag.
- No snare ghost notes (2-0: "too much snare").
- Open hi-hat on the "and" of 4 (2-0).
- Kick locked with the bass: 1-0 and a tie, so weak.
- 8th vs 16th hi-hats: no difference (2 ties).
- Less room reverb. The snare read as an echo.

These are now the default drums (`default_drums`) for every render. Earlier bass rounds
gave each line one of four random kick patterns and random hi-hats, which added noise
to those generated pair rounds. The twin tests were unaffected.
