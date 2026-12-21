"""Musical features of a generated line, used to learn from ratings."""
import numpy as np

def features(l):
    notes = l["notes"]
    real = [n for n in notes if n["kind"] != "ghost"]
    ps = [n["pitch"] for n in real]
    leaps = [abs(a - b) for a, b in zip(ps, ps[1:])] or [0]
    rel = [((n["pitch"] - n["root"]) % 12) for n in real]
    slots = [n["slot"] for n in notes]
    return {
        "notes_per_bar": len(notes) / 4,
        "real_per_bar": len(real) / 4,
        "ghost_ratio": sum(n["kind"] == "ghost" for n in notes) / len(notes),
        "pop_ratio": sum(n["kind"] == "pop" for n in notes) / len(notes),
        "offbeat": sum(n["slot"] % 4 != 0 for n in real) / max(1, len(real)),
        "e_a_slots": sum(n["slot"] % 2 == 1 for n in notes) / len(notes),
        "mean_leap": float(np.mean(leaps)),
        "octave_leaps": sum(x == 12 for x in leaps) / len(leaps),
        "chromatic_steps": sum(x == 1 for x in leaps) / len(leaps),
        "root_share": sum(r == 0 for r in rel) / max(1, len(rel)),
        "outside_tones": sum(r in (1, 11, 6) for r in rel) / max(1, len(rel)),
        "pitch_classes": len(set(p % 12 for p in ps)),
        "mean_dur": float(np.mean([n["dur"] for n in real])),
        "beat3_busy": sum(1 for s in slots if s in (8, 9)) / 4,
        "second_half_busy": sum(1 for s in slots if s >= 8) / max(1, len(slots)),
        "range": (max(ps) - min(ps)) if ps else 0,
        "bpm": l.get("bpm", 100),
        "swing": l.get("swing", 0),
    }


def harmony_connect(l):
    """Features from Jason's round-3 notes: octave/root dominance, harmonic motion,
    and whether syncopation connects (leads somewhere) or dangles."""
    notes = l["notes"]
    real = [n for n in notes if n["kind"] != "ghost"]
    t = lambda n: n["bar"] * 16 + n["slot"]
    root_share = sum((n["pitch"] - n["root"]) % 12 == 0 for n in real) / max(1, len(real))
    octave_jumps = sum(abs(a["pitch"] - b["pitch"]) == 12 for a, b in zip(real, real[1:])) / max(1, len(real) - 1)
    other_pcs = np.mean([len({(n["pitch"] - n["root"]) % 12 for n in real if n["bar"] == b} - {0}) for b in range(4)])
    # connection: consecutive real notes moving by step/third (1-4 semitones), incl. across the loop
    seq = real + real[:1]
    steps = sum(1 <= abs(a["pitch"] - b["pitch"]) <= 4 for a, b in zip(seq, seq[1:])) / max(1, len(real))
    # dangling syncopation: off-beat real note followed by >=4 sixteenths with no onset at all
    onsets = sorted(t(n) for n in notes)
    dangle = 0
    for n in real:
        if n["slot"] % 4 != 0:
            nxt = [o for o in onsets if o > t(n)]
            gap = (nxt[0] if nxt else 64 + onsets[0]) - t(n)
            dangle += gap >= 4
    # lead-in: does each bar's last real note sit at slot>=12 and move <=2 semitones into the next downbeat?
    lead = 0
    for b in range(4):
        last = [n for n in real if n["bar"] == b]
        nxt = [n for n in real if n["bar"] == (b + 1) % 4 and n["slot"] == 0]
        if last and nxt and last[-1]["slot"] >= 12 and 1 <= abs(last[-1]["pitch"] - nxt[0]["pitch"]) <= 2:
            lead += 1
    return {"root_share": root_share, "octave_jumps": octave_jumps, "other_pcs": float(other_pcs),
            "stepwise": steps, "dangle_per_bar": dangle / 4, "lead_ins": lead / 4,
            "chord_changes": len({n["root"] for n in notes}) > 1}


def shape(l):
    """Jason, round 4: not too heavy on root/5th/octave; sparse until the turnaround, busier there."""
    notes = l["notes"]
    real = [n for n in notes if n["kind"] != "ghost"]
    power = sum((n["pitch"] - n["root"]) % 12 in (0, 7) for n in real) / max(1, len(real))
    turn = [n for n in notes if n["bar"] == 3 and n["slot"] >= 8]
    main = [n for n in notes if not (n["bar"] == 3 and n["slot"] >= 8)]
    pitched = [n for n in main if n["kind"] != "ghost"]
    durs = [n["dur"] for n in real]
    return {"power_share": power, "main_density": len(pitched) / 3.5, "turnaround_notes": len(turn),
            "ghosts_per_bar": sum(n["kind"] == "ghost" for n in notes) / 4,
            "legato": sum(durs) / max(1, len(durs))}


# metrical weight of each 16th in a 4/4 bar (Longuet-Higgins & Lee): stronger = higher
METRIC = [0, -4, -3, -4, -2, -4, -3, -4, -1, -4, -3, -4, -2, -4, -3, -4]


def syncopation(l):
    """Push/pull against the beat.
    lhl:   Longuet-Higgins & Lee syncopation per bar: a note on a weak position followed by
           silence on a stronger one counts (strength difference), summed over the loop.
    push:  anticipations per bar: a note on the 'a' or '&' just before a beat that is left empty.
    pull:  delayed notes per bar: a note on the 'e' or '&' just after a beat that is left empty.
    """
    on = sorted({n["bar"] * 16 + n["slot"] for n in l["notes"] if n["kind"] != "ghost"})
    S = set(on)
    lhl = 0
    for k, t in enumerate(on):
        nxt = on[k + 1] if k + 1 < len(on) else on[0] + 64
        wt = METRIC[t % 16]
        rests = [METRIC[u % 16] for u in range(t + 1, nxt)]
        if rests and max(rests) > wt:
            lhl += max(rests) - wt
    # push/pull: a note on an odd 16th is displaced from one of its two 8th-note neighbours.
    # Its "home" is the neighbour left empty (or, if both are empty, the metrically stronger one).
    # Home after it = early (push); home before it = late (pull). The and-of-4 vs the last 16th
    # of 4 is a performance choice (Jason), so beat 4's back half is left out.
    push = pull = 0
    for t in on:
        if t % 2 == 0 or t % 16 >= 13:
            continue
        prev_t, next_t = t - 1, t + 1
        prev_empty, next_empty = (prev_t % 64) not in S, (next_t % 64) not in S
        if prev_empty and not next_empty:
            pull += 1
        elif next_empty and not prev_empty:
            push += 1
        elif prev_empty and next_empty:
            if METRIC[prev_t % 16] >= METRIC[next_t % 16]:
                pull += 1
            else:
                push += 1
    return {"lhl": lhl / 4, "lhl_excess": max(0.0, lhl / 4 - 4.0), "push": push / 4, "pull": pull / 4}
