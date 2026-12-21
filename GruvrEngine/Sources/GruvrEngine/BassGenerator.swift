/// Port of `build_line` in reference/funkbass.py (SPEC §4). Constants are tuned by ear:
/// keep them exact.
public enum BassGenerator {
    // MARK: Constants

    /// Onset weight per 16th: 1 e & a 2 e & a 3 e & a 4 e & a (SPEC §4.2).
    static let slotWeights: [Double] = [
        0.98, 0.30, 0.45, 0.42, 0.18, 0.42, 0.62, 0.35, 0.22, 0.45, 0.55, 0.35, 0.30, 0.42, 0.50, 0.55,
    ]

    static let domDegrees: [(Int, Double)] = [
        (0, 3), (12, 0.9), (10, 2.5), (7, 1.4), (-5, 0.8), (4, 2.2), (3, 0.8), (9, 1.2), (5, 0.8), (2, 0.7),
    ]
    static let minDegrees: [(Int, Double)] = [
        (0, 3), (12, 0.9), (10, 2.5), (7, 1.4), (-5, 0.8), (3, 2.7), (5, 1.3), (9, 0.9), (2, 0.7),
    ]

    /// Degree weights (semitones above the root; -5 is the low 5th). Python models only
    /// min and dom (SPEC §3). On a major-7 chord the bass leaves the 7th out (Jason,
    /// 2026-12-21); half-diminished swaps in its own 5th and 6th.
    static func degreeWeights(_ q: ChordQuality) -> [(Int, Double)] {
        switch q {
        case .dominant: domDegrees
        case .minor: minDegrees
        case .major7: domDegrees.filter { $0.0 != 10 }
        case .halfDim: minDegrees.map { (swapHalfDim($0.0), $0.1) }
        }
    }

    private static func swapHalfDim(_ d: Int) -> Int {
        switch d {
        case 7: 6
        case -5: -6
        case 9: 8
        default: d
        }
    }

    /// Voice-leading weight for an interval: steps connect, octaves pump.
    static func near(_ interval: Int) -> Double {
        switch abs(interval) {
        case 0: 0.5
        case 1: 1.6
        case 2: 1.8
        case 3: 1.6
        case 4: 1.4
        case 5: 1.0
        case 7: 0.9
        case 12: 0.35
        default: 0.6
        }
    }

    /// Roots sit at MIDI 28–39, E1 to D#2 (SPEC §4.5).
    public static func rootMidi(_ pitchClass: Int) -> Int {
        28 + ((pitchClass - 4) % 12 + 12) % 12
    }

    static let lowestPitch = 28
    static let highestPitch = 55

    static func fold(_ p: Int) -> Int {
        var p = p
        while p > highestPitch { p -= 12 }
        while p < lowestPitch { p += 12 }
        return p
    }

    // MARK: Motif

    struct MotifNote: Equatable {
        var slot: Int
        var kind: BassNoteKind
        var deg: Int?
        var dur: Int
    }

    static func makeRhythm(_ rng: inout SeededRNG, _ style: BassStyle) -> [Int] {
        let d = style.params.density
        while true {
            var on = slotWeights.map { _ in false }
            for (i, w) in slotWeights.enumerated() {
                on[i] = rng.unit() < min(0.99, w * d)
            }
            on[0] = true
            let slots = on.indices.filter { on[$0] }
            if style.onsetRange.contains(slots.count) { return slots }
        }
    }

    static func makeMotif(_ rng: inout SeededRNG, _ style: BassStyle, _ quality: ChordQuality) -> [MotifNote] {
        let st = style.params
        let slots = makeRhythm(&rng, style)
        var motif: [MotifNote] = []
        for (i, s) in slots.enumerated() {
            let gap = (i + 1 < slots.count ? slots[i + 1] : 16) - s
            var kind = BassNoteKind.note
            var deg: Int?
            if s == 0 {
                deg = 0
            } else if s % 4 == 2 && rng.unit() < st.pop {
                deg = 12
                kind = .pop
            } else if s % 4 != 0 && rng.unit() < st.ghost {
                kind = .ghost
            } else {
                let prev = motif.last(where: { $0.deg != nil })?.deg ?? 0
                deg = rng.weighted(degreeWeights(quality).map { ($0.0, $0.1 * near($0.0 - prev)) })
            }
            let dur: Int
            if kind == .ghost {
                dur = 1
            } else if rng.unit() < st.legato {
                dur = min(gap, 4)
            } else {
                dur = gap == 1 ? 1 : rng.choice([1, 1, 1, 2])   // staccato won 4-0
            }
            motif.append(MotifNote(slot: s, kind: kind, deg: deg, dur: max(1, min(dur, gap))))
        }
        // Extra ghost notes in empty off-beats next to a note (the "chk" between notes).
        let taken = Set(motif.map(\.slot))
        for s in 1..<16 where !taken.contains(s) && s % 4 != 0 {
            if rng.unit() < st.ghost * 0.6 && (taken.contains(s - 1) || taken.contains(s + 1)) {
                motif.append(MotifNote(slot: s, kind: .ghost, deg: nil, dur: 1))
            }
        }
        motif.sort { $0.slot < $1.slot }
        return motif
    }

    /// Bar 2: 1–2 changes (SPEC §4.5).
    static func vary(_ rng: inout SeededRNG, _ motif: [MotifNote], _ quality: ChordQuality) -> [MotifNote] {
        var m = motif
        for _ in 0..<rng.choice([1, 2]) {
            let cands = m.indices.filter { m[$0].slot != 0 }
            if cands.isEmpty { break }
            let i = rng.choice(cands)
            let r = rng.unit()
            if r < 0.5 && m[i].kind != .ghost {
                m[i].deg = rng.weighted(degreeWeights(quality))
            } else if r < 0.75 {
                m.remove(at: i)
            } else {
                m[i].kind = .ghost
                m[i].deg = nil
                m[i].dur = 1
            }
        }
        return m
    }

    /// Fits a motif degree to the chord it lands on. The third rule is Python's (SPEC §4.5).
    /// Python has no major-7 or half-diminished chords: on a major 7 a motif's 7th becomes the
    /// 6th, since the bass avoids the 7th there; on a half-diminished chord the 5th and 6th flatten.
    static func adapt(_ deg: Int, to q: ChordQuality, _ rng: inout SeededRNG) -> Int {
        var d = deg
        if q.third == 4 && d == 3 {
            if rng.unit() < 0.75 { d = 4 }   // minor-chord motif over a major-third chord
        } else if q.third == 3 && d == 4 {
            d = 3
        }
        if q == .major7 && (d == 10 || d == 11) { d = 9 }
        if q.seventh == 10 && d == 11 { d = 10 }
        if q.fifth == 6 {
            if d == 7 { d = 6 }
            if d == -5 { d = -6 }
            if d == 9 { d = 8 }
        } else {
            if d == 6 { d = 7 }
            if d == -6 { d = -5 }
            if d == 8 { d = 9 }
        }
        return d
    }

    // MARK: Line

    /// Builds a bass line over the whole of `harmony` as a 4-bar riff (SPEC §4.5, §4.10). The
    /// motif and its lay-back are shared by every bar. `variation` (0-1) is how far the line
    /// strays from strict repetition: the chance that bar 2 of the riff is varied, that a later
    /// riff draws its own variation, that a riff ending mid-section gets a fill, and that a
    /// repeated note re-decides its third. The section always ends with a fill. At 1 this is
    /// Python's `build_line`.
    public static func buildLine(harmony: HarmonyGrid, style: BassStyle, variation: Double = 1,
                                 rng: inout SeededRNG) -> BassLine {
        let st = style.params
        let barCount = harmony.bars
        let q0 = harmony.chord(at: 0).quality
        var motif = makeMotif(&rng, style, q0)

        // Lay back: move 1-2 recurring motif notes a 16th late (SPEC §4.4).
        var late = 0
        if rng.unit() < 0.6 {
            var taken = Set(motif.map(\.slot))
            let movable = motif.indices.filter {
                motif[$0].kind != .ghost && [2, 4, 6, 8, 10, 12].contains(motif[$0].slot)
                    && !taken.contains(motif[$0].slot + 1)
            }
            let k = min(movable.count, rng.choice([1, 1, 2]))
            for i in rng.sample(movable, k) {
                taken.remove(motif[i].slot)
                motif[i].slot += 1
                taken.insert(motif[i].slot)
                motif[i].dur = max(1, motif[i].dur - 1)
                late += 1
            }
            motif.sort { $0.slot < $1.slot }
        }

        // The riff: bars 1 and 3 the motif, bar 2 a variation (or the motif again), bar 4 the
        // motif, cut at slot 8 when it has a fill.
        let phrases = barCount / 4
        let firstBar2 = rng.unit() < variation ? vary(&rng, motif, q0) : motif
        var bars: [[MotifNote]] = []
        var hasFill: [Bool] = []
        for p in 0..<phrases {
            var bar2 = firstBar2
            if p > 0 && rng.unit() < variation {
                bar2 = rng.unit() < variation ? vary(&rng, motif, q0) : motif
            }
            let fill = p == phrases - 1 || rng.unit() < variation
            hasFill.append(fill)
            bars += [motif, bar2, motif, fill ? motif.filter { $0.slot < 8 } : motif]
        }

        // Each repeat of a note re-decides its third (a minor-chord motif over a major-third
        // chord) only with probability `variation`, so the riff keeps its colour.
        var thirds: [String: Int] = [:]
        var notes: [BassNote] = []
        for (b, bar) in bars.enumerated() {
            for x in bar {
                let chord = harmony.chord(bar: b, slot: x.slot)
                let r = rootMidi(chord.root)
                var pitch: Int?
                if x.kind != .ghost, let deg = x.deg {
                    let key = "\(x.slot) \(deg) \(chord.symbol)"
                    let d: Int
                    if let known = thirds[key], rng.unit() >= variation {
                        d = known
                    } else {
                        d = adapt(deg, to: chord.quality, &rng)
                        thirds[key] = d
                    }
                    var p = r + d
                    if p < lowestPitch { p += 12 }
                    pitch = p
                }
                notes.append(BassNote(bar: b, slot: x.slot, kind: x.kind, pitch: pitch, dur: x.dur, root: r))
            }
        }

        // A fill runs into the next phrase's first root (the loop wraps).
        var fills: [FillType?] = []
        for (p, fill) in hasFill.enumerated() {
            guard fill else { fills.append(nil); continue }
            let phraseEnd = p * 4 + 3
            let target = rootMidi(harmony.chord(bar: phraseEnd + 1, slot: 0).root) + (rng.unit() < 0.3 ? 12 : 0)
            let type = rng.choice(FillType.allCases)
            fills.append(type)
            notes += turnaround(harmony: harmony, bar: phraseEnd, fill: type, target: target, rng: &rng)
        }

        // Bars with a fill have the turnaround; the others connect to the next bar.
        let fillBars = Set(hasFill.indices.filter { hasFill[$0] }.map { $0 * 4 + 3 })
        let connecting = (0..<barCount).filter { !fillBars.contains($0) }

        // Chromatic approach into chord changes: the last pitched note before a new root.
        for b in connecting {
            let cur = harmony.chord(bar: b, slot: 15), next = harmony.chord(bar: b + 1, slot: 0)
            guard next.root != cur.root, rng.unit() < st.approach else { continue }
            let nr = rootMidi(next.root)
            let tail = notes.indices.filter { notes[$0].bar == b && notes[$0].isPitched && notes[$0].slot >= 12 }
            if let t = tail.last {
                notes[t].pitch = nr + rng.choice([-1, 1])
                notes[t].kind = .note
            } else {
                // Python files this note under the next root; kept for scoring parity.
                notes.append(BassNote(bar: b, slot: 15, kind: .note, pitch: nr + rng.choice([-1, 1]), dur: 1, root: nr))
            }
        }

        // Lead-ins: step into the next downbeat, even without a chord change.
        for b in connecting {
            let nr = rootMidi(harmony.chord(bar: b + 1, slot: 0).root)
            let tail = notes.indices.filter { notes[$0].bar == b && notes[$0].isPitched && notes[$0].slot >= 12 }
            if let t = tail.last {
                let dist = abs(notes[t].pitch! - nr) % 12
                if ![1, 2, 10, 11].contains(dist) && rng.unit() < 0.7 {
                    notes[t].pitch = nr + rng.choice([-2, -1, 1, 2])
                    notes[t].kind = .note
                }
            } else if rng.unit() < 0.6 {
                let slot = rng.choice([14, 15])
                let root = rootMidi(harmony.chord(bar: b, slot: slot).root)
                notes.append(BassNote(bar: b, slot: slot, kind: .note, pitch: nr + rng.choice([-2, -1, 2]), dur: 1, root: root))
            }
        }

        return BassLine(bars: barCount, style: style, fills: fills, lateShifts: late, notes: finish(notes, bars: barCount))
    }

    /// Beats 3-4 of a phrase's last bar: a 4-6 note run into `target` (SPEC §4.7).
    static func turnaround(harmony: HarmonyGrid, bar: Int, fill: FillType, target: Int, rng: inout SeededRNG) -> [BassNote] {
        var target = target
        let chord4 = harmony.chord(bar: bar, slot: 8)
        let r4 = rootMidi(chord4.root)
        let k = rng.choice([4, 5, 5, 6])
        let slots = Set([13, 14, 15] + rng.sample([8, 9, 10, 11, 12], k - 3)).sorted()
        let n = slots.count
        var scale = Set<Int>()
        for o in [-12, 0, 12, 24] {
            for d in chord4.quality.scale where (26..<58).contains(r4 + o + d) {
                scale.insert(r4 + o + d)
            }
        }
        let sc = scale.sorted()
        if (fill == .runUp || fill == .enclosure) && target < 38 { target += 12 }
        if fill == .runDown && target > 44 { target -= 12 }

        var path: [Int]
        switch fill {
        case .enclosure:   // scale walk, then circle the target: above, below
            let below = sc.filter { $0 < target - 1 }
            path = Array(below.suffix(n - 2)) + [target + 1, target - 1]
        case .chromaticRun:
            let d = rng.unit() < 0.5 ? 1 : -1
            path = (0..<n).map { target - d * (n - $0) }
        case .runUp:
            let end = target - 1
            path = Array(sc.filter { $0 < end }.suffix(n - 1)) + [end]
        case .runDown:
            let end = target + 1
            path = Array(sc.filter { $0 > end }.prefix(n - 1).reversed()) + [end]
        }
        if path.count < n { path = Array(repeating: path[0], count: n - path.count) + path }
        path = Array(path.suffix(n))

        return zip(slots, path).map { slot, p in
            BassNote(bar: bar, slot: slot, kind: .note, pitch: fold(p), dur: 1,
                     root: rootMidi(harmony.chord(bar: bar, slot: slot).root))
        }
    }

    /// Stable sort by time, keep the first note per 16th, clamp lengths to the next onset,
    /// and fold pitches into range.
    static func finish(_ notes: [BassNote], bars: Int) -> [BassNote] {
        let sorted = notes.enumerated().sorted { a, b in
            a.element.time != b.element.time ? a.element.time < b.element.time : a.offset < b.offset
        }.map(\.element)
        var out: [BassNote] = []
        var seen = Set<Int>()
        for n in sorted where seen.insert(n.time).inserted {
            out.append(n)
        }
        for i in out.indices {
            let next = i + 1 < out.count ? out[i + 1].time : bars * Grid.slotsPerBar
            out[i].dur = max(1, min(out[i].dur, next - out[i].time))
            if let p = out[i].pitch { out[i].pitch = fold(p) }
        }
        return out
    }
}
