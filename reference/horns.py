"""
horns.py — 3-part funk horn parts (trumpet, alto sax, trombone) over a fixed bass line.

A part is built from:
  form      pads | stabs | call (pads in bars 1 and 3, stabs in 2 and 4) | pad_punch (pads with
            one stab per bar)
  voicing   three-note voicings from guide tones and tensions, chosen chord to chord for the
            smallest voice movement, with the top voice kept in a register band
  rhythm    stab positions either interlock with the bass (land where it rests) or hit with
            it (double its accents); pads start on the one, or anticipate it by an 8th or 16th
  shape     stab length, swells on pads, and a turnaround figure in bar 4

Every note is a chord event: {bar, slot, dur, pitches:[bottom, middle, top], kind, vel}.
The same choices are recorded on the part (its "genes"), so features and the model can learn
from them directly.
"""
import json, math, random, struct, subprocess, os
import numpy as np
from scipy.signal import butter, lfilter
import funkbass as fb

SR = fb.SR
PC = fb.PC

# voicing templates, bottom to top, as semitones above the chord root (may exceed 12)
VOICINGS = {
    "min": {"close":   [3, 7, 10],         # b3  5   b7   (span a 5th)
            "cluster": [10, 14, 15],       # b7  9   b3   (b3 rubs on the 9)
            "close9":  [7, 10, 14],        # 5   b7  9
            "guide":   [3, 10, 14],        # b3  b7  9
            "drop":    [10, 15, 19],       # b7  b3  5
            "quartal": [5, 10, 15],        # 11  b7  b3   (stacked 4ths)
            "triad":   [3, 7, 12]},        # b3  5   1
    "dom": {"close":   [4, 7, 10],         # 3   5   b7
            "cluster": [9, 10, 16],        # 13  b7  3    (13 rubs on the b7)
            "close9":  [7, 10, 14],        # 5   b7  9
            "guide":   [4, 10, 14],        # 3   b7  9
            "drop":    [10, 16, 21],       # b7  3   13
            "quartal": [4, 9, 14],         # 3   13  9
            "triad":   [4, 7, 12]},        # 3   5   1
}
FORMS = ["pads", "stabs", "call", "pad_punch"]
HORN_LEVEL = 0.42
TIGHT = ["close", "cluster", "close9"]
SPREAD = ["guide", "drop", "quartal", "triad"]


def parse_chord(c):
    q = "min" if c.endswith("m7") else "dom"
    return c[:-2] if q == "min" else c[:-1], q


def voice(root, q, vtype, prev_top, band):
    """Place a template so the top voice is nearest prev_top inside the band."""
    rel = VOICINGS[q][vtype]
    base = 48 + (PC[root] - 0) % 12          # root around C3..B3
    best = None
    for octv in (-12, 0, 12, 24):
        p = [base + octv + r for r in rel]
        top = p[-1]
        if not (band[0] <= top <= band[1]):
            continue
        cost = abs(top - prev_top) if prev_top else abs(top - sum(band) / 2)
        if best is None or cost < best[0]:
            best = (cost, p)
    if best is None:                          # fall back to the nearest octave
        p = [base + r for r in rel]
        while p[-1] < band[0]:
            p = [x + 12 for x in p]
        while p[-1] > band[1]:
            p = [x - 12 for x in p]
        return p
    return best[1]


def bass_onsets(bass):
    return {(n["bar"], n["slot"]) for n in bass["notes"]}


def stab_slots(rng, bass, bar, k, interlock, laid_back):
    """k stab positions in a bar: interlock = favour 16ths where the bass rests."""
    on = bass_onsets(bass)
    w = {s: fb.SLOT_W[s] for s in range(1, 13)}     # nothing late in beat 4 (round 1: "felt like mistakes")
    for s in w:
        if (bar, s) in on:
            w[s] *= (0.25 if interlock else 2.5)
        if laid_back and s % 4 == 1:
            w[s] *= 1.6
    out = []
    for _ in range(k):
        cand = {s: v for s, v in w.items() if all(abs(s - o) >= 2 for o in out)}
        if not cand:
            break
        s = rng.choices(list(cand), weights=list(cand.values()))[0]
        out.append(s)
    return sorted(out)


def revoice(part, bass, vtype):
    """The same part, every chord re-voiced with another template (rhythm untouched)."""
    chords = [parse_chord(c) for c in bass["chords"]]
    t = json.loads(json.dumps(part))
    t["genes"]["vtype"] = vtype
    prev = None
    for e in t["events"]:
        root, q = chords[e["bar"]]
        v = voice(root, q, vtype, prev, t["genes"]["band"])
        if e["kind"] == "stab" and e["bar"] == 3 and e["slot"] >= 8 and t["genes"]["turnaround"].startswith("two"):
            orig, new_base = e["pitches"], voice(root, q, part["genes"]["vtype"], None, t["genes"]["band"])
            shift = orig[-1] - new_base[-1]           # keep the turnaround's step motion
            v = [x + shift for x in v]
        e["pitches"] = v
        prev = v[-1]
    return t


def make_part(rng, bass, form=None):
    chords = [parse_chord(c) for c in bass["chords"]]
    g = dict(
        # horn round 2: stab parts 5-0, call-and-response 4-1, chords cut by a stab 2-3,
        # held chords 1-4 (and 0-5 in round 1)
        form=form or rng.choices(FORMS, weights=[0.15, 1.0, 0.9, 0.5])[0],
        vtype=rng.choice(TIGHT),                     # tight beat spread 4-0 in voicing twins
        band=rng.choice([(67, 74), (70, 77), (72, 79)]),
        interlock=rng.random() < 0.6,
        laid_back=rng.random() < 0.5,
        stabs_per_bar=rng.choice([1, 2, 2, 3]),
        stab_len=rng.choice([1, 1, 2]),
        anticipate=0,                                # never before the change (round 1: early chords lost)
        swell=rng.random() < 0.4,
        turnaround=rng.choice(["none", "one", "two_up", "two_down"]),   # the bass owns the turn
    )
    events, prev_top = [], None
    for b, (root, q) in enumerate(chords):
        v = voice(root, q, g["vtype"], prev_top, g["band"])
        prev_top = v[-1]
        pad_bar = g["form"] == "pads" or g["form"] == "pad_punch" or (g["form"] == "call" and b % 2 == 0)
        stab_bar = g["form"] == "stabs" or (g["form"] == "call" and b % 2 == 1) or g["form"] == "pad_punch"
        end = 8 if (b == 3 and g["turnaround"] != "none") else 16
        if pad_bar:
            start = 0
            if g["anticipate"] and b > 0:
                # the pad lands early: steal the end of the previous bar
                start = -g["anticipate"]
            length = (end - start) if g["form"] != "pad_punch" else min(10, end - start)
            events.append(dict(bar=b, slot=start, dur=length - 1, pitches=v, kind="pad",
                               vel=0.40 if g["swell"] else 0.45, swell=g["swell"]))
        if stab_bar:
            k = 1 if g["form"] == "pad_punch" else g["stabs_per_bar"]
            for s in stab_slots(rng, bass, b, k, g["interlock"], g["laid_back"]):
                if s >= end or (pad_bar and g["form"] != "pad_punch"):
                    continue
                if g["form"] == "pad_punch" and s < 10:
                    s = rng.choice([10, 11, 12])
                events.append(dict(bar=b, slot=s, dur=g["stab_len"], pitches=v, kind="stab", vel=0.95))
    # turnaround figure in beats 3-4 of bar 4, landing toward bar 1's voicing
    if g["turnaround"] != "none":
        root, q = chords[3]
        v = voice(root, q, g["vtype"], prev_top, g["band"])
        slots = {"one": [rng.choice([8, 10])], "two_up": [8, 10], "two_down": [8, 10]}[g["turnaround"]]
        sc = fb.scale_for(q)
        r = PC[root]

        def step(x, d):            # move one pitch to the next scale tone up (d=1) or down (d=-1)
            y = x + d
            while (y - r) % 12 not in sc:
                y += d
            return y
        for k, s in enumerate(slots):
            # diatonic planing: every voice walks by scale step toward the last hit
            n_steps = {"one": 0, "two_up": k - 1, "two_down": 1 - k}[g["turnaround"]]
            p = list(v)
            for _ in range(abs(n_steps)):
                p = [step(x, 1 if n_steps > 0 else -1) for x in p]
            events.append(dict(bar=3, slot=s, dur=1, pitches=p, kind="stab", vel=1.0))
    # normalise anticipations (negative slots move to the end of the previous bar)
    for e in events:
        if e["slot"] < 0:
            e["bar"] -= 1
            e["slot"] += 16
            e["dur"] += 0
    events.sort(key=lambda e: (e["bar"], e["slot"]))
    # one section, one chord at a time: each event stops before the next one starts
    for e, nxt in zip(events, events[1:]):
        gap = (nxt["bar"] * 16 + nxt["slot"]) - (e["bar"] * 16 + e["slot"])
        e["dur"] = max(1, min(e["dur"], gap - (1 if e["kind"] == "pad" else 0)))
    events = [e for i, e in enumerate(events)
              if not (i + 1 < len(events) and (events[i + 1]["bar"], events[i + 1]["slot"]) == (e["bar"], e["slot"]))]
    return dict(genes=g, events=events)


# ---------------------------------------------------------------- features & rules
def horn_features(part, bass):
    ev = part["events"]
    stabs = [e for e in ev if e["kind"] == "stab"]
    on = bass_onsets(bass)
    clash = sum((e["bar"], e["slot"]) in on for e in stabs) / max(1, len(stabs))
    tops = [e["pitches"][-1] for e in ev]
    motion = np.mean([abs(a - b) for a, b in zip(tops, tops[1:])]) if len(tops) > 1 else 0
    sus = sum(e["dur"] for e in ev if e["kind"] == "pad") / 64
    return dict(stabs_per_bar=len(stabs) / 4, unison_with_bass=clash, top_motion=float(motion),
                sustain_share=sus, offbeat_stabs=sum(e["slot"] % 4 != 0 for e in stabs) / max(1, len(stabs)))


def rules_score(part, bass):
    """Starting rules carried over from the bass tests: syncopated, laid back, not busy,
    staccato stabs, and leave the bass room."""
    f, g = horn_features(part, bass), part["genes"]
    s = 0.0
    s += 1.0 * f["offbeat_stabs"]                     # syncopation
    s -= 1.0 * max(0, f["stabs_per_bar"] - 2.5)       # busy
    s += 0.5 * (g["stab_len"] == 1)                   # staccato
    s += 0.4 * g["laid_back"]
    s -= 0.8 * max(0, f["top_motion"] - 4)            # smooth voice leading
    return round(s, 3)


# ---------------------------------------------------------------- brass synth
def _lp(x, fc):
    b, a = butter(2, min(fc, SR / 2 - 200) / (SR / 2))
    return lfilter(b, a, x)


def brass_note(freq, dur, vel, kind, swell, bright, rng):
    """Additive brass.
    stab: near-instant attack (3 ms), bright from the first cycle, a quick lip "fall-in"
          from slightly sharp, a breath burst, then a punchy decay: so short hits speak.
    pad:  slower attack (or a swell), brightness that grows with loudness, gentle vibrato.
    Each note is normalised, so vel is its real level."""
    rel = 0.03 if kind == "stab" else 0.14
    n = int((dur + rel) * SR)
    t = np.arange(n) / SR
    off = min(n, int(dur * SR))
    if kind == "stab":
        env = np.minimum(1, t / 0.003) * (0.55 + 0.45 * np.exp(-t / 0.06))
        cents = 35 * np.exp(-t / 0.012)                     # lip fall-in
        loud = np.ones(n)                                   # bright from the start
    else:
        att = 0.30 if swell else 0.06
        env = np.minimum(1, t / att)
        if swell:
            env *= 0.45 + 0.55 * np.minimum(1, t / max(dur, 0.1))
        cents = 0.4 * 100 * np.sin(2 * np.pi * 5.3 * t) * np.clip((t - 0.25) / 0.3, 0, 1) * (dur > 0.45)
        loud = env
    if off < n:
        env[off:] = env[max(0, off - 1)] * np.exp(-(t[off:] - dur) / (rel / 3))
    f_inst = freq * 2 ** (cents / 1200)
    phase = 2 * np.pi * np.cumsum(f_inst) / SR + rng.uniform(0, 6.28)
    out = np.zeros(n)
    roll = (5.0 + 7.0 * bright) if kind == "stab" else None
    for h in range(1, 18):
        if h * freq > 10000:
            break
        if kind == "stab":
            a = h ** -0.8 * np.exp(-h / roll)
        else:
            a = h ** -1.0 * np.exp(-h / (2.0 + 8.0 * bright * loud))
        out += a * np.sin(h * phase)
    out /= np.max(np.abs(out[: max(1, off)])) + 1e-9          # normalise the tone itself
    out *= env * vel
    if kind == "stab":                                        # breath / tongue noise on the attack
        nz = rng.standard_normal(min(n, int(0.025 * SR)))
        b1, a1 = butter(2, [1200 / (SR / 2), 5000 / (SR / 2)], btype="band")
        nz = lfilter(b1, a1, nz) * np.exp(-np.arange(len(nz)) / (0.008 * SR))
        out[: len(nz)] += 0.25 * vel * nz / (np.max(np.abs(nz)) + 1e-9)
    return out


def render_horns(part, bass, seed):
    rng = np.random.default_rng(seed)
    s16 = 60 / bass["bpm"] / 4
    total = 2 * 64 * s16 + 1.0
    buf = np.zeros(int(total * SR))
    # trombone, alto, trumpet: darker to brighter, slightly different levels
    voices = [(0.45, 0.85), (0.6, 0.75), (0.85, 0.8)]
    for L in range(2):
        for e in part["events"]:
            step = L * 64 + e["bar"] * 16 + e["slot"]
            if step < 0:
                continue
            at = step * s16 + (bass["swing"] * s16 if step % 2 == 1 else 0) + rng.normal(0, 0.004)
            dur = max(1, e["dur"]) * s16 * (0.8 if e["kind"] == "stab" else 0.98)
            for p, (bright, lvl) in zip(e["pitches"], voices):
                f = 440 * 2 ** ((p - 69) / 12) * (1 + rng.normal(0, 0.0015))
                x = brass_note(f, dur, e["vel"], e["kind"], e.get("swell"), bright, rng)
                i = max(0, int(at * SR))
                j = min(len(buf), i + len(x))
                buf[i:j] += lvl * x[:j - i]
    buf = _lp(buf, 9000)
    return buf / (np.max(np.abs(buf)) + 1e-9)


def read_wav(path):
    with open(path, "rb") as f:
        data = f.read()
    return np.frombuffer(data[44:], dtype="<i2").astype(np.float64) / 32767


def write_wav(path, x):
    pcm = (np.clip(x, -1, 1) * 32767).astype("<i2")
    with open(path, "wb") as f:
        f.write(b"RIFF" + struct.pack("<I", 36 + pcm.nbytes) + b"WAVEfmt " +
                struct.pack("<IHHIIHH", 16, 1, 1, SR, SR * 2, 2, 16) + b"data" + struct.pack("<I", pcm.nbytes))
        f.write(pcm.tobytes())


def render_mix(part, bass, path_mp3, seed):
    tmp = path_mp3[:-4] + "_bass.wav"
    fb.render(bass, tmp, seed=seed)            # the same bass + drums under every part
    base = read_wav(tmp)
    horns = render_horns(part, bass, seed + 1)
    n = min(len(base), len(horns))
    mix = base[:n] * 0.8 + horns[:n] * HORN_LEVEL
    mix = np.tanh(mix * 1.2)
    mix *= 0.89 / np.max(np.abs(mix))
    wav = path_mp3[:-4] + ".wav"
    write_wav(wav, mix)
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-b:a", "128k", path_mp3], check=True)
    os.remove(tmp); os.remove(wav)
