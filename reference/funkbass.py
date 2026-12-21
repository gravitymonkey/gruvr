"""
funkbass.py — a rule-based funk bass line generator.

Pipeline: generate many candidates -> score each one -> keep the best, diverse set.

A line is a 4-bar loop on a 16th-note grid. It is built as:
  1. a one-bar rhythm cell (weighted per 16th slot, "the one" almost always on)
  2. a motif = that rhythm plus a scale degree for each onset (relative to the chord root)
  3. bars = the motif transposed to each bar's chord, with a variation in bar 2,
     chromatic approach notes into chord changes, and a fill at the end of bar 4
Ghost (dead) notes and octave "pops" are separate note kinds.

Outputs per line: a MIDI file, a rendered MP3 (Karplus-Strong bass + synth drums),
and a JSON record with the notes, used by the listening page.

Usage:  python funkbass.py [--n 12] [--seed 7] [--out out]
"""
import argparse, json, math, os, random, struct, subprocess
import numpy as np
from scipy.signal import butter, lfilter, fftconvolve

SR = 44100
PC = {"C": 0, "Db": 1, "D": 2, "Eb": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "Ab": 8, "A": 9, "Bb": 10, "B": 11}

# 4-bar progressions: (label, [(root, quality) per bar])
PROGRESSIONS = [
    ("E7 vamp", [("E", "dom")] * 4),
    ("Am7 vamp", [("A", "min")] * 4),
    ("Em7 | A7", [("E", "min"), ("A", "dom"), ("E", "min"), ("A", "dom")]),
    ("Dm7 | G7", [("D", "min"), ("D", "min"), ("G", "dom"), ("G", "dom")]),
    ("Gm7 | C7", [("G", "min"), ("C", "dom"), ("G", "min"), ("C", "dom")]),
    ("F#m7 | B7", [("F#", "min"), ("F#", "min"), ("B", "dom"), ("B", "dom")]),
    ("Cm7 | F7", [("C", "min"), ("F", "dom"), ("C", "min"), ("F", "dom")]),
    ("E7 | A7 | E7 | B7", [("E", "dom"), ("A", "dom"), ("E", "dom"), ("B", "dom")]),
    ("Bbm7 vamp", [("Bb", "min")] * 4),
    ("G7 | F7", [("G", "dom"), ("G", "dom"), ("F", "dom"), ("F", "dom")]),
    ("Am7 | D7", [("A", "min"), ("D", "dom"), ("A", "min"), ("D", "dom")]),
    ("E7 | E7 | A7 | B7", [("E", "dom"), ("E", "dom"), ("A", "dom"), ("B", "dom")]),
    ("Cm7 | Fm7 | Cm7 | Bb7", [("C", "min"), ("F", "min"), ("C", "min"), ("Bb", "dom")]),
    ("Em7 | A7 | Dm7 | G7", [("E", "min"), ("A", "dom"), ("D", "min"), ("G", "dom")]),
]
DRUM_LEVEL = 0.42  # raised for the drum tests (set in drum_twins.py)
HEMIOLA_P = 0.0   # 3-against-4 in bars 2-3: off (round 8)
# one-chord vamps got voted down as static: try them less often
PROG_W = [0.3 if len({c for c, _ in ch}) == 1 else 1.0 for _, ch in PROGRESSIONS]

# Degree weights (semitones above the chord root; -5 = the low fifth)
DEGREES = {
    "dom": {0: 3, 12: 0.9, 10: 2.5, 7: 1.4, -5: 0.8, 4: 2.2, 3: 0.8, 9: 1.2, 5: 0.8, 2: 0.7},
    "min": {0: 3, 12: 0.9, 10: 2.5, 7: 1.4, -5: 0.8, 3: 2.7, 5: 1.3, 9: 0.9, 2: 0.7},
}

# Onset probability for each 16th slot in a bar (1 e & a  2 e & a  3 e & a  4 e & a)
SLOT_W = [0.98, 0.30, 0.45, 0.42, 0.18, 0.42, 0.62, 0.35, 0.22, 0.45, 0.55, 0.35, 0.30, 0.42, 0.50, 0.55]
# (beat-2 twin test: the and-of-2 beat the downbeat of 2, so slot 4 is down and slot 6 up;
#  sync test: behind the beat beat ahead of it, so the "e"s are up and the "a"s before beats down)

STYLES = {
    #            density ghost  pop   approach legato  bright
    "slap":      dict(d=0.85, g=0.30, pop=0.30, ap=0.5, leg=0.05, br=1.0),
    "finger":    dict(d=0.85, g=0.22, pop=0.10, ap=0.6, leg=0.12, br=0.45),
    "chromatic": dict(d=0.95, g=0.22, pop=0.15, ap=0.9, leg=0.10, br=0.55),
    "sparse":    dict(d=0.65, g=0.28, pop=0.25, ap=0.4, leg=0.10, br=0.6),
}

# Style sampling weights: Laplace-smoothed like rates from the rated rounds, with chromatic
# raised from 0.31 to 0.60 (its early losses were about busyness; sparser chromatic lines won
# 3-0 and 2-0). Used when no taste.json is given. SPEC §4.1.
STYLE_W = {"sparse": 0.61, "finger": 0.71, "slap": 0.43, "chromatic": 0.60}

ADJ = ["Greasy", "Velvet", "Stank", "Rubber", "Chrome", "Sticky", "Low", "Slow-Cooked", "Electric",
       "Nervous", "Crooked", "Sunday", "Hot", "Basement", "Cosmic", "Loose"]
NOUN = ["Elevator", "Pocket", "Strut", "Grease Trap", "Shuffle", "Hustle", "Lowrider", "Bounce",
        "Sidewinder", "Payday", "Backbone", "Stomp", "Turnaround", "Breakdown", "Thermostat", "Heel-Toe"]


def wchoice(rng, d):
    keys = list(d)
    return rng.choices(keys, weights=[d[k] for k in keys])[0]


def root_midi(name):
    return 28 + (PC[name] - 4) % 12  # E1..D#2


# ---------------------------------------------------------------- generation
def make_rhythm(rng, st):
    while True:
        on = [rng.random() < min(0.99, w * st["d"]) for w in SLOT_W]
        on[0] = True
        n = sum(on)
        lo, hi = (3, 6) if st["d"] < 0.8 else (4, 7)
        if lo <= n <= hi:
            return [i for i, x in enumerate(on) if x]


def near(iv):
    """Voice-leading weight for an interval in semitones: steps connect, octaves pump."""
    iv = abs(iv)
    return {0: 0.5, 1: 1.6, 2: 1.8, 3: 1.6, 4: 1.4, 5: 1.0, 7: 0.9, 12: 0.35}.get(iv, 0.6)


def make_motif(rng, style, quality):
    st = STYLES[style]
    slots = make_rhythm(rng, st)
    motif = []
    for i, s in enumerate(slots):
        nxt = slots[i + 1] if i + 1 < len(slots) else 16
        gap = nxt - s
        kind = "note"
        if s == 0:
            deg = 0
        elif s % 4 == 2 and rng.random() < st["pop"]:
            deg, kind = 12, "pop"
        elif s % 4 != 0 and rng.random() < st["g"]:
            deg, kind = None, "ghost"
        else:
            prev = next((m["deg"] for m in reversed(motif) if m["deg"] is not None), 0)
            deg = wchoice(rng, {d: w * near(d - prev) for d, w in DEGREES[quality].items()})
        if kind == "ghost":
            dur = 1
        elif rng.random() < st["leg"]:
            dur = min(gap, 4)
        else:
            dur = 1 if gap == 1 else rng.choice([1, 1, 1, 2])   # staccato won 4-0
        motif.append(dict(slot=s, kind=kind, deg=deg, dur=max(1, min(dur, gap))))
    # fill some empty 16ths with ghost notes (the "chk" between notes)
    taken = {m["slot"] for m in motif}
    for s in range(1, 16):
        if s not in taken and s % 4 != 0 and rng.random() < st["g"] * 0.6:
            if (s - 1) in taken or (s + 1) in taken:
                motif.append(dict(slot=s, kind="ghost", deg=None, dur=1))
    motif.sort(key=lambda m: m["slot"])
    return motif


def vary(rng, motif, quality):
    m = [dict(x) for x in motif]
    for _ in range(rng.choice([1, 2])):
        cands = [x for x in m if x["slot"] != 0]
        if not cands:
            break
        x = rng.choice(cands)
        r = rng.random()
        if r < 0.5 and x["kind"] != "ghost":
            x["deg"] = wchoice(rng, DEGREES[quality])
        elif r < 0.75:
            m.remove(x)
        else:
            x["kind"], x["deg"], x["dur"] = "ghost", None, 1
    return m


def scale_for(quality):
    return [0, 2, 3, 5, 7, 9, 10] if quality == "min" else [0, 2, 4, 5, 7, 9, 10]


def build_line(rng, prog_idx, style, fill_w=None):
    label, chords = PROGRESSIONS[prog_idx]
    st = STYLES[style]
    q0 = chords[0][1]
    motif = make_motif(rng, style, q0)
    # lay back: move 1-2 recurring motif notes a 16th late (won Jason's sync test 3-0 over early)
    late = 0
    if rng.random() < 0.6:
        taken = {m["slot"] for m in motif}
        movable = [m for m in motif if m["kind"] != "ghost" and m["slot"] in (2, 4, 6, 8, 10, 12)
                   and m["slot"] + 1 not in taken]
        for m in rng.sample(movable, min(len(movable), rng.choice([1, 1, 2]))):
            taken.discard(m["slot"]); m["slot"] += 1; taken.add(m["slot"])
            m["dur"] = max(1, m["dur"] - 1)
            late += 1
        motif.sort(key=lambda m: m["slot"])
    bars = [motif, vary(rng, motif, q0), motif, [dict(x) for x in motif]]
    # bar 4 turnaround: beats 3-4 become a busier run into the loop's first root
    target = root_midi(chords[0][0]) + (12 if rng.random() < 0.3 else 0)
    bars[3] = [x for x in bars[3] if x["slot"] < 8]
    fills = ["run_up", "run_down", "enclosure", "chromatic_run"]
    ftype = rng.choices(fills, weights=[(fill_w or {}).get(f, 0.5) for f in fills])[0]
    notes = []
    for b, (bar, (root, q)) in enumerate(zip(bars, chords)):
        r = root_midi(root)
        for x in bar:
            if x["kind"] == "ghost":
                pitch = None
            else:
                deg = x["deg"]
                if q == "dom" and deg == 3 and rng.random() < 0.75:
                    deg = 4   # minor-chord motif over a dominant chord: take the major third
                elif q == "min" and deg == 4:
                    deg = 3
                pitch = r + deg
                if pitch < 28:
                    pitch += 12
            notes.append(dict(bar=b, slot=x["slot"], kind=x["kind"], pitch=pitch, dur=x["dur"], root=r))
    r4, q4 = root_midi(chords[3][0]), chords[3][1]
    k = rng.choice([4, 5, 5, 6])
    slots = sorted(set([13, 14, 15] + rng.sample([8, 9, 10, 11, 12], k - 3)))
    n_f = len(slots)
    sc = sorted({r4 + o + d for o in (-12, 0, 12, 24) for d in scale_for(q4)} & set(range(26, 58)))
    if ftype in ("run_up", "enclosure") and target < 38:
        target += 12               # leave room below the target for the run
    if ftype == "run_down" and target > 44:
        target -= 12               # ...or above it
    if ftype == "enclosure":       # scale walk, then circle the target: above, below, (land on the one)
        walk = [p for p in sc if p < target - 1][-(n_f - 2):]
        path = walk + [target + 1, target - 1]
    elif ftype == "chromatic_run":
        d = 1 if rng.random() < 0.5 else -1
        path = [target - d * (n_f - i) for i in range(n_f)]
    else:                          # scale run ending a half step from the target
        up = ftype == "run_up"
        end = target - 1 if up else target + 1
        if up:
            path = [p for p in sc if p < end][-(n_f - 1):] + [end]
        else:
            path = [p for p in sc if p > end][:n_f - 1][::-1] + [end]
    path = ([path[0]] * n_f + path)[-n_f:]
    for sl, pch in zip(slots, path):
        while pch > 55:
            pch -= 12
        while pch < 28:
            pch += 12
        notes.append(dict(bar=3, slot=sl, kind="note", pitch=pch, dur=1, root=r4))
    # chromatic approach into chord changes: last real note before a new root
    for b in range(3):
        if chords[b + 1][0] != chords[b][0] and rng.random() < st["ap"]:
            tail = [n for n in notes if n["bar"] == b and n["kind"] != "ghost" and n["slot"] >= 12]
            nr = root_midi(chords[b + 1][0])
            if tail:
                tail[-1]["pitch"] = nr + rng.choice([-1, 1])
                tail[-1]["kind"] = "note"
            else:
                notes.append(dict(bar=b, slot=15, kind="note", pitch=nr + rng.choice([-1, 1]), dur=1, root=nr))
    # lead-ins: bars 1-3 end by stepping into the next bar's downbeat, even without a chord change
    for b in range(3):
        nr = root_midi(chords[b + 1][0])
        tail = [n for n in notes if n["bar"] == b and n["kind"] != "ghost" and n["slot"] >= 12]
        if tail and abs(tail[-1]["pitch"] - nr) % 12 not in (1, 2, 10, 11) and rng.random() < 0.7:
            tail[-1]["pitch"] = nr + rng.choice([-2, -1, 1, 2])
            tail[-1]["kind"] = "note"
        elif not tail and rng.random() < 0.6:
            notes.append(dict(bar=b, slot=rng.choice([14, 15]), kind="note",
                              pitch=nr + rng.choice([-2, -1, 2]), dur=1, root=root_midi(chords[b][0])))
    # occasional implied metric modulation: bars 2-3 re-timed to dotted quarters (3 against 4),
    # landing back in step at the bar-4 downbeat. Won 3 of 4 twin pairs, but "you can get tired
    # of those", so it's a device used now and then, not a rule.
    hem = 0
    # Round 8: inserted mid-loop it went 0-5 ("untenable"), so it's off by default.
    if rng.random() < HEMIOLA_P:
        cell = [m["deg"] for m in motif if m["deg"] is not None][:3] or [0, 7, 10]
        cell = (cell * 3)[:3]
        notes = [n for n in notes if n["bar"] not in (1, 2)]
        for k, g in enumerate(range(16, 48, 6)):
            bar, slot = divmod(g, 16)
            r = root_midi(chords[bar][0])
            pch = r + cell[k % 3]
            while pch > 55:
                pch -= 12
            while pch < 28:
                pch += 12
            notes.append(dict(bar=bar, slot=slot, kind="note", pitch=pch, dur=3, root=r))
            if rng.random() < 0.5:
                gb, gs = divmod(g + 3, 16)
                notes.append(dict(bar=gb, slot=gs, kind="ghost", pitch=None, dur=1, root=root_midi(chords[gb][0])))
        hem = 2
    notes.sort(key=lambda n: (n["bar"], n["slot"]))
    # dedupe same slot
    out, seen = [], set()
    for n in notes:
        k = (n["bar"], n["slot"])
        if k not in seen:
            seen.add(k)
            out.append(n)
    # clamp durations to the next onset
    for i, n in enumerate(out):
        t = n["bar"] * 16 + n["slot"]
        nt = (out[i + 1]["bar"] * 16 + out[i + 1]["slot"]) if i + 1 < len(out) else 64
        n["dur"] = max(1, min(n["dur"], nt - t))
        if n["pitch"] is not None:
            while n["pitch"] > 55:
                n["pitch"] -= 12
            while n["pitch"] < 28:
                n["pitch"] += 12
    return dict(progression=label, chords=[f"{r}{'m7' if q == 'min' else '7'}" for r, q in chords],
                style=style, notes=out, fill=ftype, late_shifts=late, early_shifts=0, hemiola_bars=hem)


# ---------------------------------------------------------------- scoring
def score(line):
    notes = line["notes"]
    real = [n for n in notes if n["kind"] != "ghost"]
    s = 0.0
    per_bar = len(notes) / 4
    s -= abs(per_bar - (6.5 if line["style"] == "sparse" else 9)) * 0.6
    off = sum(1 for n in real if n["slot"] % 4 != 0) / max(1, len(real))
    from features import syncopation as _sync
    lhl = _sync(line)["lhl"]
    s += 1.2 * min(lhl, 3.75) - 2.0 * max(0, lhl - 4.0)   # syncopation, up to a sweet spot
    # (round 9: at 4-5, the less syncopated line won 7 of 8; "busier than I'd like")
    from features import shape as _shape
    sh = _shape(line)
    s -= 0.8 * max(0, sh["main_density"] - 5.5)            # pitched notes per bar (fewer pitches: 1-2, not the fix)
    s += 0.2 * min(sh["ghosts_per_bar"], 3)                 # ghosts: mildly good (thin test was confounded)
    s -= 2.0 * max(0, sh["legato"] - 1.3)                   # short and percussive: staccato won 4-0
    s += 0.8 * line.get("late_shifts", 0) - 0.4 * line.get("early_shifts", 0)   # laid back, not pushed
    ps = [n["pitch"] for n in real]
    leaps = [abs(a - b) for a, b in zip(ps, ps[1:])]
    if leaps:
        s -= max(0, np.mean(leaps) - 7) * 0.8                # not too jumpy
        s += 0.3 if 12 in leaps else 0                      # one octave jump is fine...
        s += 0.5 if 1 in leaps else 0                       # a chromatic step somewhere
    s += min(len(set(p % 12 for p in ps)), 5) * 0.3        # some pitch variety
    run = max_run = 1
    for a, b in zip(ps, ps[1:]):
        run = run + 1 if a == b else 1
        max_run = max(max_run, run)
    s -= max(0, max_run - 3) * 1.0                          # not one-note mush
    b3 = [n for n in notes if n["slot"] in (8, 9)]
    s += 0.4 * (4 - len(b3)) / 4                            # leave air around beat 3
    # Jason, round 3: not octave-heavy, real harmonic motion, syncopation that connects
    from features import harmony_connect
    h = harmony_connect(line)
    s -= max(0, h["root_share"] - 0.45) * 6                 # root/octave pumping
    s -= h["octave_jumps"] * 4                              # ...and octave bouncing
    s -= max(0, 2 - h["other_pcs"]) * 1.5                   # each bar uses 2+ tones besides the root
    s += h["stepwise"] * 4                                  # notes connect by step or third
    s += h["lead_ins"] * 2                                  # bars lead into the next downbeat
    s -= h["dangle_per_bar"] * 1.0                          # off-beat notes left hanging
    s -= 0 if h["chord_changes"] else 1.0                   # one-chord vamps read as static
    gr = sum(1 for n in notes if n["kind"] == "ghost") / max(1, len(notes))
    s += 1.0 if 0.1 <= gr <= 0.35 else 0                    # some ghost-note texture...
    s -= max(0, gr - 0.35) * 10                             # ...but mostly real notes
    need = 3 if line["style"] == "sparse" else 4.5
    s -= max(0, need - len(real) / 4) * 2
    return round(s, 3)


def taste_score(line, taste):
    """Learned preference: sum of feature weights times standardized features."""
    from features import features
    f = features(line)
    return sum(w * (f[k] - taste["mu"][k]) / taste["sd"][k] for k, w in taste["weights"].items())


def generate(n=12, seed=7, pool=600, taste=None, strength=1.5, wildcards=3, model=None, prog=None):
    rng = random.Random(seed)
    t = taste or {}
    styles = list(STYLES)
    sw = [t.get("style", STYLE_W).get(x, 0.5) for x in styles]
    cands = []
    for _ in range(pool):
        pidx = [x for x, _ in PROGRESSIONS].index(prog) if prog else rng.choices(range(len(PROGRESSIONS)), weights=PROG_W)[0]
        line = build_line(rng, pidx,
                          rng.choices(styles, weights=sw)[0], t.get("fill"))
        line["base"] = score(line)
        line["taste"] = round(taste_score(line, taste), 3) if taste else 0.0
        line["score"] = round(line["base"] + strength * line["taste"], 3)
        cands.append(line)
    cands.sort(key=lambda l: -l["score"])
    picked, used = [], {}

    def take(c, cap_s, cap_p=99 if prog else 2):
        kp, ks = c["progression"], c["style"]
        if c in picked or used.get(kp, 0) >= cap_p or used.get(ks, 0) >= cap_s:
            return False
        if c.get("hemiola_bars") and sum(1 for p in picked if p.get("hemiola_bars")) >= max(1, n // 4):
            return False   # 3-against-4 is a spice: a quarter of a round at most
        used[kp] = used.get(kp, 0) + 1
        used[ks] = used.get(ks, 0) + 1
        picked.append(c)
        return True

    exploit = n - (wildcards if (taste or model) else 0)
    if model:   # Bayesian model: exploit by posterior mean, explore by upper confidence bound
        good = sorted(cands, key=lambda l: -l["base"])[:len(cands) // 2]   # rules still filter out junk
        for c in good:
            c["logit"], c["var"] = model.logit(c)
            c["p_like"] = round(model.prob(c), 3)
        # rank by the hand-written rules: on held-out pair rounds they beat or tied the model
        # every time; the model's job is choosing what to ask (wildcards and pairs)
        for c in sorted(good, key=lambda l: -l["base"]):
            if len(picked) == exploit:
                break
            take(c, 4)
        for c in sorted([c for c in good if c not in picked], key=lambda l: -(l["logit"] + 1.5 * math.sqrt(l["var"]))):
            if len(picked) == n:
                break
            if take(c, 5, 99 if prog else 3):
                c["wildcard"] = True
    elif taste:   # exploit: best by combined score, with per-style quotas from the votes
        quota = {x: math.ceil(exploit * w / sum(sw)) for x, w in zip(styles, sw)}
        for c in cands:
            if len(picked) == exploit:
                break
            take(c, quota[c["style"]])
        # explore: good base score, but a style or fill we have least evidence about
        rest = sorted([c for c in cands if c not in picked], key=lambda l: -l["base"])[:150]
        for c in sorted(rest, key=lambda l: (sum(p["style"] == l["style"] for p in picked)
                                            + sum(p["fill"] == l["fill"] for p in picked), -l["base"])):
            if len(picked) == n:
                break
            if any(p.get("wildcard") and p["style"] == c["style"] for p in picked):
                continue  # one wildcard per style
            if take(c, 6, 3):
                c["wildcard"] = True
    else:       # first round: best 2 of every style, then fill by score
        for cap_s in (2, 4):
            for c in cands:
                if len(picked) == n:
                    break
                take(c, cap_s)
    picked.sort(key=lambda l: (l.get("wildcard", False), -l["score"]))
    bpms, swings = [92, 96, 98, 100, 104, 108, 112], [0.0, 0.04, 0.08, 0.12]
    names = set()
    old = set()
    for f in [x for x in __import__("glob").glob("history/*.json") if not x.endswith("pairs.json")]:
        old |= {l["name"] for l in json.load(open(f))["lines"]}
    for i, c in enumerate(picked):
        while True:
            a_, n_ = rng.choice(ADJ), rng.choice(NOUN)
            if a_ not in names and n_ not in names and f"{a_} {n_}" not in old:
                names.update([a_, n_])
                nm = f"{a_} {n_}"
                break
        c.update(id=i + 1, name=nm,
                 bpm=rng.choices(bpms, weights=[t.get("bpm", {}).get(str(b), 0.5) for b in bpms])[0],
                 swing=rng.choices(swings, weights=[t.get("swing", {}).get(str(x), 0.5) for x in swings])[0],
                 kick=rng.choice([[0, 10], [0, 7, 10], [0, 8, 11], [0, 3, 10]]))
        c.setdefault("wildcard", False)
    return picked, len(cands)


# ---------------------------------------------------------------- MIDI
def vlq(v):
    b = [v & 0x7F]
    v >>= 7
    while v:
        b.append((v & 0x7F) | 0x80)
        v >>= 7
    return bytes(reversed(b))


def velocity(n):
    if n["kind"] == "ghost":
        return 40
    if n["kind"] == "pop":
        return 118
    return 112 if n["slot"] == 0 else (96 if n["slot"] % 4 == 0 else 88)


def write_midi(line, path, loops=2):
    tpq = 480
    t16 = tpq // 4
    ev = []
    for L in range(loops):
        for n in line["notes"]:
            st = (L * 64 + n["bar"] * 16 + n["slot"]) * t16
            if n["slot"] % 2 == 1:
                st += int(line["swing"] * t16)
            p = n["pitch"] if n["pitch"] is not None else n["root"]
            length = t16 // 3 if n["kind"] == "ghost" else int(n["dur"] * t16 * 0.85)
            ev.append((st, 0x90, p, velocity(n)))
            ev.append((st + length, 0x80, p, 0))
    ev.sort(key=lambda e: (e[0], e[1] == 0x90))
    trk = bytearray()
    trk += b"\x00\xFF\x51\x03" + (60_000_000 // line["bpm"]).to_bytes(3, "big")
    trk += b"\x00\xC0" + bytes([36 if line["style"] == "slap" else 33])
    last = 0
    for t, st, p, v in ev:
        trk += vlq(t - last) + bytes([st, p, v])
        last = t
    trk += b"\x00\xFF\x2F\x00"
    with open(path, "wb") as f:
        f.write(b"MThd" + struct.pack(">IHHH", 6, 0, 1, tpq))
        f.write(b"MTrk" + struct.pack(">I", len(trk)) + trk)


# ---------------------------------------------------------------- audio
def lp(x, fc, order=2):
    b, a = butter(order, min(fc, SR / 2 - 100) / (SR / 2))
    return lfilter(b, a, x)


def hp(x, fc, order=2):
    b, a = butter(order, fc / (SR / 2), btype="high")
    return lfilter(b, a, x)


def pluck(freq, dur, bright, t60, rng, slap=False):
    """Karplus-Strong string, computed one period-block at a time."""
    N = max(2, int(round(SR / freq)))
    L = int((dur + 0.03) * SR)
    exc = rng.standard_normal(N)
    exc = lp(exc, freq * (4 + 16 * bright), 2)
    if slap:
        exc[:6] += np.linspace(4, 0, 6)  # thumb transient
    y = np.zeros(L + N + 1)
    y[1:N + 1] = exc
    d = 10 ** (-3 / (t60 * freq))
    start = N + 1
    while start < len(y):
        end = min(start + N, len(y))
        k = end - start
        y[start:end] = d * 0.5 * (y[start - N:start - N + k] + y[start - N - 1:start - N - 1 + k])
        start = end
    y = lp(y[1:L + 1], min(6000, freq * (8 + 30 * bright)), 2)
    y /= np.max(np.abs(y)) + 1e-9
    t = np.arange(L) / SR
    y += 0.6 * np.sin(2 * np.pi * freq * t) * np.exp(-t / (t60 * 0.5))  # body/sub
    env = np.ones(L)
    rel = int(0.03 * SR)
    off = int(dur * SR)
    env[off:off + rel] = np.linspace(1, 0, len(env[off:off + rel]))  # fret-hand mute
    env[off + rel:] = 0
    return y * env / (np.max(np.abs(y)) + 1e-9)


def ghost_thump(rng):
    L = int(0.05 * SR)
    x = rng.standard_normal(L) * np.exp(-np.arange(L) / (0.012 * SR))
    return lp(x, 700) * 2.5


def drums(rng):
    t = np.arange(int(0.35 * SR)) / SR
    # kick: low body plus a 2nd-harmonic punch and a beater click, so it reads on small speakers
    f = 55 + 110 * np.exp(-t / 0.025)
    ph = 2 * np.pi * np.cumsum(f) / SR
    kick = np.sin(ph) * np.exp(-t / 0.18) + 0.35 * np.sin(2 * ph) * np.exp(-t / 0.05)
    click = lp(hp(rng.standard_normal(len(t)), 1500), 6000) * np.exp(-t / 0.004)
    kick += 0.6 * click / (np.max(np.abs(click)) + 1e-9)
    ts = np.arange(int(0.22 * SR)) / SR
    sn = hp(lp(rng.standard_normal(len(ts)), 9000), 1500) * np.exp(-ts / 0.09) * 1.0
    sn += np.sin(2 * np.pi * 200 * ts) * np.exp(-ts / 0.05) * 0.6
    th = np.arange(int(0.06 * SR)) / SR
    hat = hp(rng.standard_normal(len(th)), 5000) * np.exp(-th / 0.02) * 1.0
    return kick, sn, hat


def add(buf, x, at, g):
    i = max(0, int(at * SR))
    if i >= len(buf):
        return
    j = min(len(buf), i + len(x))
    buf[i:j] += x[:j - i] * g


def default_drums(line):
    """Drums settled by the drum tests: kick locks with the bass, open hat on the and-of-4
    (2-0), backbeat dead on time (2-0 over laid back), no snare ghost notes (2-0: "too much
    snare"). Hi-hat density made no difference (2 ties), so 8ths."""
    on = {(n["bar"], n["slot"]) for n in line["notes"] if n["kind"] != "ghost"}
    kick = [[0] + [s for s in (3, 6, 7, 10, 11, 14) if (b, s) in on][:2] for b in range(4)]
    return dict(kick=kick, hats="8", open_hat=True, ghosts=False, snare_late_ms=0)


def render(line, path_wav, loops=2, seed=0):
    rng = np.random.default_rng(seed)
    st = STYLES[line["style"]]
    s16 = 60 / line["bpm"] / 4
    total = loops * 64 * s16 + 1.0
    bass = np.zeros(int(total * SR))
    drm = np.zeros_like(bass)
    kick, sn, hat = drums(rng)
    ghost = ghost_thump(rng)
    th = np.arange(int(0.22 * SR)) / SR
    open_hat = hp(np.random.default_rng(3).standard_normal(len(th)), 6000) * np.exp(-th / 0.07) * 0.8

    def when(step):
        return step * s16 + (line["swing"] * s16 if step % 2 == 1 else 0)

    for L in range(loops):
        for n in line["notes"]:
            step = L * 64 + n["bar"] * 16 + n["slot"]
            at = when(step) + rng.normal(0, 0.003)
            if n["kind"] == "ghost":
                add(bass, ghost, at, 0.5)
                continue
            f = 440 * 2 ** ((n["pitch"] - 69) / 12)
            br = min(1.0, st["br"] + (0.35 if n["kind"] == "pop" else 0) + (0.15 if n["slot"] == 0 else 0))
            x = pluck(f, n["dur"] * s16 * 0.92, br, 1.2, rng, slap=(line["style"] == "slap" and n["slot"] % 4 == 0))
            add(bass, x, at, velocity(n) / 127)
        spec = line.get("drums") or default_drums(line)
        for b in range(4) if spec else []:
            # deterministic drums from a spec, so twins differ only in the element under test
            base = L * 64 + b * 16
            late = spec.get("snare_late_ms", 0) / 1000
            for k in spec["kick"][b]:
                add(drm, kick, when(base + k), 0.9)
            for k in (4, 12):
                add(drm, sn, when(base + k) + late, 0.7)
            for k in range(16):
                if spec["open_hat"] and k == 14:
                    add(drm, open_hat, when(base + k), 0.7)
                    continue
                if spec["hats"] == "16" or k % 2 == 0:
                    add(drm, hat, when(base + k), 0.55 if k % 4 == 0 else (0.38 if k % 2 == 0 else 0.24))
            if spec["ghosts"]:
                for k in (7, 9, 15):
                    if not (spec["open_hat"] and k == 15):
                        add(drm, sn, when(base + k) + late, 0.24)
        for b in range(4) if not spec else []:
            base = L * 64 + b * 16
            for k in line["kick"]:
                add(drm, kick, when(base + k), 0.9)
            for k in (4, 12):
                add(drm, sn, when(base + k), 0.7)
            for k in range(16):
                if k % 2 == 0 or rng.random() < 0.35:
                    add(drm, hat, when(base + k), 0.55 if k % 4 == 0 else (0.38 if k % 2 == 0 else 0.22))
                if k % 4 in (1, 3) and rng.random() < 0.08:
                    add(drm, sn, when(base + k), 0.12)  # ghost snare
    bass = lp(bass, 1200 + 3800 * st["br"])
    mix = 0.75 * bass / (np.max(np.abs(bass)) + 1e-9) + DRUM_LEVEL * drm / (np.max(np.abs(drm)) + 1e-9)
    # small room: decaying filtered noise impulse, mostly on the drums
    rt = np.arange(int(0.45 * SR)) / SR
    ir = lp(np.random.default_rng(1).standard_normal(len(rt)), 5000) * np.exp(-rt / 0.09)
    ir /= np.sqrt(np.sum(ir ** 2))
    room = fftconvolve(0.25 * bass / (np.max(np.abs(bass)) + 1e-9) + drm / (np.max(np.abs(drm)) + 1e-9), ir)[:len(mix)]
    mix = mix + 0.05 * room     # less room: the snare read as an "echo" in the drum tests
    mix = np.tanh(mix * 1.3)
    mix *= 0.89 / np.max(np.abs(mix))
    pcm = (mix * 32767).astype("<i2")
    with open(path_wav, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + pcm.nbytes) + b"WAVEfmt " +
                struct.pack("<IHHIIHH", 16, 1, 1, SR, SR * 2, 2, 16) + b"data" + struct.pack("<I", pcm.nbytes))
        f.write(pcm.tobytes())


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=12)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--out", default="out")
    ap.add_argument("--taste", help="taste.json from learn.py")
    ap.add_argument("--strength", type=float, default=1.5)
    ap.add_argument("--prog", help="use one progression for every line, e.g. 'Em7 | A7'")
    ap.add_argument("--model", help="model.json from model.py (replaces --taste scoring)")
    a = ap.parse_args()
    os.makedirs(f"{a.out}/midi", exist_ok=True)
    os.makedirs(f"{a.out}/audio", exist_ok=True)
    taste = json.load(open(a.taste)) if a.taste else None
    mdl = None
    if a.model:
        from model import Model
        mdl = Model.from_json(json.load(open(a.model)))
    lines, pool = generate(a.n, a.seed, taste=taste, strength=a.strength if not mdl else 0, model=mdl, prog=a.prog)
    for line in lines:
        stem = f"{line['id']:02d}"
        write_midi(line, f"{a.out}/midi/{stem} {line['name']}.mid")
        wav = f"{a.out}/audio/{stem}.wav"
        render(line, wav, seed=line["id"])
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", f"{a.out}/audio/{stem}.mp3"], check=True)
        os.remove(wav)
        print(f"{stem}  {line['name']:<22} {line['style']:<10} {line['fill']:<15} {line['progression']:<18} {line['bpm']} bpm  "
              f"base {line['base']:.2f} " + (f"p(like) {line['p_like']:.2f}" if 'p_like' in line else f"taste {line['taste']:+.2f}")
              + ('  wildcard' if line['wildcard'] else ''))
    with open(f"{a.out}/lines.json", "w") as f:
        json.dump(dict(pool=pool, lines=lines), f)
    if mdl:   # the most informative A/B match-ups for this batch
        with open(f"{a.out}/pairs.json", "w") as f:
            json.dump([list(p) for p in mdl.choose_pairs(lines, 12)], f)


if __name__ == "__main__":
    main()
