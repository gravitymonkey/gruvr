/// Horn forms (SPEC §5.1), with weights from the user's picks.
public enum HornForm: String, Codable, Sendable, CaseIterable {
    case stabs                    // 5-0
    case call                     // held chords in bars 1 and 3, stabs in 2 and 4: 4-1
    case padPunch = "pad_punch"   // a held chord cut off by one stab at slots 10-12: 2-3
    case pads                     // held chords throughout: 1-4 and 0-5

    var weight: Double {
        switch self {
        case .stabs: 1.0
        case .call: 0.9
        case .padPunch: 0.5
        case .pads: 0.15
        }
    }
}

/// Tight voicings only: spread lost 4-0 (SPEC §5.2).
public enum HornVoicing: String, Codable, Sendable, CaseIterable {
    case close, cluster, close9

    public var title: String {
        switch self {
        case .close: "Close"
        case .cluster: "Cluster"
        case .close9: "Close 9"
        }
    }

    /// Semitones above the root, bottom to top. The templates are Python's min and dom
    /// shapes, with each quality's own 3rd, 5th and 7th (SPEC §3).
    public func template(_ q: ChordQuality) -> [Int] {
        switch self {
        case .close: [q.third, q.fifth, q.seventh]                          // 3 5 7
        case .cluster: q.family == .min ? [q.seventh, 14, q.third + 12]     // 7 9 3
                                        : [9, q.seventh, q.third + 12]      // 13 7 3
        case .close9: [q.fifth, q.seventh, 14]                              // 5 7 9
        }
    }
}

/// The bar-4 figure; the bass owns the turnaround (SPEC §5.3 rule 3).
public enum HornTurnaround: String, Codable, Sendable, CaseIterable {
    case none, one
    case twoUp = "two_up"
    case twoDown = "two_down"
}

/// The choices behind a part ("genes" in horns.py).
public struct HornGenes: Equatable, Codable, Sendable {
    public var form: HornForm
    public var voicing: HornVoicing
    /// MIDI range the top voice is placed in.
    public var bandLow: Int
    public var bandHigh: Int
    /// Whether the section sometimes lands on a bass note for emphasis. The rest of the time
    /// it sits in the bass's gaps (Jason, 2026-12-21: offset the bass, landing with it
    /// sometimes; Python's 40% "hit with the bass" takes are gone).
    public var emphasis: Bool
    public var laidBack: Bool
    public var stabsPerBar: Int
    public var stabLength: Int
    public var swell: Bool
    public var turnaround: HornTurnaround
}

public enum HornEventKind: String, Codable, Sendable {
    case pad, stab
}

/// One chord played by the section: trombone, alto sax and trumpet, bottom to top.
public struct HornEvent: Equatable, Codable, Sendable {
    public var bar: Int
    public var slot: Int
    public var dur: Int
    public var pitches: [Int]
    public var kind: HornEventKind
    /// 0-1, as in horns.py.
    public var level: Double
    public var swell: Bool

    public var time: Int { bar * Grid.slotsPerBar + slot }
    public var end: Int { time + dur }
}

public struct HornPart: Equatable, Codable, Sendable {
    public var bars: Int
    public var genes: HornGenes
    public var events: [HornEvent]

    public var stabsPerBar: Double {
        Double(events.filter { $0.kind == .stab }.count) / Double(bars)
    }
}

/// Port of `make_part` in reference/horns.py (SPEC §5), playing a repeating 4-bar riff.
/// The three horns always hit together. Python plays one chord per bar.
/// Here chords can change on any beat, so every event takes the voicing of the chord at its
/// start, held chords split at each change, and nothing starts in the two 16ths before a
/// change or sounds across one (rule 1: no anticipations).
public enum HornGenerator {
    static let bands = [(67, 74), (70, 77), (72, 79)]

    /// `variation` (0-1) is the chance that a stab bar draws a new rhythm instead of
    /// repeating the riff's: within a riff, and from one riff to the next. `voicing` nil lets
    /// the take pick; choosing one changes only the pitches, not the rhythm.
    public static func part(harmony: HarmonyGrid, bass: BassLine, form: HornForm? = nil, voicing: HornVoicing? = nil,
                            variation: Double = Variation.default, seed: UInt64) -> HornPart {
        // Salted so a song's parts can share one seed without drawing the same numbers.
        var rng = SeededRNG(seed: seed ^ 0x4F52_4E53_4F52_4E53)
        return makePart(harmony: harmony, bass: bass, form: form, voicing: voicing, variation: variation, rng: &rng)
    }

    static func genes(form: HornForm?, rng: inout SeededRNG) -> HornGenes {
        let f = form ?? rng.weighted(HornForm.allCases.map { ($0, $0.weight) })
        let band = rng.choice(bands)
        return HornGenes(
            form: f,
            voicing: rng.choice(HornVoicing.allCases),
            bandLow: band.0, bandHigh: band.1,
            emphasis: rng.unit() < 0.5,
            laidBack: rng.unit() < 0.5,
            stabsPerBar: rng.choice([1, 2, 2, 3]),
            stabLength: rng.choice([1, 1, 2]),
            swell: rng.unit() < 0.4,
            turnaround: rng.choice(HornTurnaround.allCases)
        )
    }

    /// Places a template so the top voice is nearest `prevTop` inside the band.
    static func voice(root: Int, quality: ChordQuality, voicing: HornVoicing, prevTop: Int?, band: (Int, Int)) -> [Int] {
        let rel = voicing.template(quality)
        let base = 48 + root
        var best: (cost: Double, pitches: [Int])?
        for octave in [-12, 0, 12, 24] {
            let p = rel.map { base + octave + $0 }
            let top = p.last!
            guard (band.0...band.1).contains(top) else { continue }
            let cost = prevTop.map { Double(abs(top - $0)) } ?? abs(Double(top) - Double(band.0 + band.1) / 2)
            if best == nil || cost < best!.cost { best = (cost, p) }
        }
        if let best { return best.pitches }
        var p = rel.map { base + $0 }
        while p.last! < band.0 { p = p.map { $0 + 12 } }
        while p.last! > band.1 { p = p.map { $0 - 12 } }
        return p
    }

    /// `k` stab positions in a bar, at least 2 apart, from slots 1-12 (rule 2: nothing late
    /// in beat 4), favouring 16ths where the bass rests. `first` are positions already taken.
    static func stabSlots(_ rng: inout SeededRNG, bassOnsets: Set<Int>, bar: Int, k: Int,
                          laidBack: Bool, first: [Int] = []) -> [Int] {
        var w: [Int: Double] = [:]
        for s in 1...12 {
            var x = BassGenerator.slotWeights[s]
            if bassOnsets.contains(bar * 16 + s) { x *= 0.25 }
            if laidBack && s % 4 == 1 { x *= 1.6 }
            w[s] = x
        }
        var out = first
        for _ in first.count..<max(first.count, k) {
            let cand = (1...12).filter { s in out.allSatisfy { abs(s - $0) >= 2 } }
            if cand.isEmpty { break }
            out.append(rng.weighted(cand.map { ($0, w[$0]!) }))
        }
        return out.sorted()
    }

    static func makePart(harmony: HarmonyGrid, bass: BassLine, form: HornForm?, voicing chosen: HornVoicing? = nil, variation: Double,
                         rng: inout SeededRNG) -> HornPart {
        var g = genes(form: form, rng: &rng)
        // Set after the draws, so the rest of the take comes out the same.
        if let chosen { g.voicing = chosen }
        let band = (g.bandLow, g.bandHigh)
        let total = harmony.totalSixteenths
        let bassOnsets = Set(bass.notes.map(\.time))
        let pitchedBass = Set(bass.notes.filter(\.isPitched).map(\.time))
        let fillBars = Set(bass.fillBars)

        /// A bar's stab rhythm: on an emphasis take one hit lands on a pitched bass note, the
        /// rest fill the bass's gaps.
        func drawRhythm(bar: Int) -> [Int] {
            let k = g.form == .padPunch ? 1 : g.stabsPerBar
            var first: [Int] = []
            let allowed = g.form == .padPunch ? 10...12 : 1...12
            let landing = allowed.filter { pitchedBass.contains(bar * 16 + $0) }
            if g.emphasis && !landing.isEmpty {
                first = [rng.weighted(landing.map { ($0, BassGenerator.slotWeights[$0]) })]
            }
            var slots = stabSlots(&rng, bassOnsets: bassOnsets, bar: bar, k: k, laidBack: g.laidBack, first: first)
            if g.form == .padPunch {
                slots = slots.map { $0 < 10 ? rng.choice([10, 11, 12]) : $0 }
            }
            return Array(Set(slots)).sorted()
        }
        var firstRiff: [Int: [Int]] = [:]   // phrase bar -> rhythm, from the first riff
        var riffRhythm: [Int]?               // this riff's rhythm, repeated in its stab bars

        // One voicing per stretch of harmony, chained for the smallest top-voice move.
        let changes = (0..<total).filter { $0 == 0 || harmony.isChange(at: $0) }
        var voicingAt: [Int: [Int]] = [:]
        var prevTop: Int?
        for c in changes {
            let chord = harmony.chord(at: c)
            let v = voice(root: chord.root, quality: chord.quality, voicing: g.voicing, prevTop: prevTop, band: band)
            voicingAt[c] = v
            prevTop = v.last
        }
        func voicing(at t: Int) -> [Int] { voicingAt[changes.last { $0 <= t }!]! }
        func nextChange(after t: Int) -> Int { changes.first { $0 > t } ?? total }
        /// Rule 1: nothing starts in the two 16ths before a change.
        func anticipates(_ t: Int) -> Bool { harmony.isChange(at: t + 1) || harmony.isChange(at: t + 2) }

        var events: [HornEvent] = []
        for b in 0..<harmony.bars {
            let pb = b % 4
            if pb == 0 { riffRhythm = nil }
            let barStart = b * 16
            let padBar = g.form == .pads || g.form == .padPunch || (g.form == .call && pb % 2 == 0)
            let stabBar = g.form == .stabs || (g.form == .call && pb % 2 == 1) || g.form == .padPunch
            // Rule 3: the bass fill owns beats 3-4 of its bar, so the horns stop at beat 3 there.
            // (Python keeps playing on "none"; the hard rule says rest.)
            let end = fillBars.contains(b) ? 8 : 16
            if padBar {
                // Held chords, split at each change.
                let padEnd = barStart + (g.form == .padPunch ? min(10, end) : end)
                var a = barStart
                while a < padEnd {
                    let z = min(padEnd, nextChange(after: a))
                    events.append(HornEvent(bar: b, slot: a - barStart, dur: z - a - 1, pitches: voicing(at: a),
                                            kind: .pad, level: g.swell ? 0.40 : 0.45, swell: g.swell))
                    a = z
                }
            }
            if stabBar {
                // Repeat the first riff's rhythm for this bar, else this riff's, else draw one;
                // each repeat is redrawn with probability `variation`.
                let rhythm: [Int]
                if b >= 4, let r = firstRiff[pb], rng.unit() >= variation {
                    rhythm = r
                } else if let r = riffRhythm, rng.unit() >= variation {
                    rhythm = r
                } else {
                    rhythm = drawRhythm(bar: b)
                }
                if riffRhythm == nil { riffRhythm = rhythm }
                if b < 4 { firstRiff[pb] = rhythm }
                // Bars with a held chord (other than pad_punch) don't stab.
                for s in rhythm where !(padBar && g.form != .padPunch) {
                    if s >= end { continue }   // rule 3, also after pad_punch's move (Python misses that)
                    let t = barStart + s
                    if anticipates(t) { continue }
                    events.append(HornEvent(bar: b, slot: s, dur: min(g.stabLength, nextChange(after: t) - t),
                                            pitches: voicing(at: t), kind: .stab, level: 0.95, swell: false))
                }
            }
            // The turnaround figure, where the bass has a fill: beats 3-4, planing by scale
            // step into the bar's own voicing.
            if fillBars.contains(b) && g.turnaround != .none {
                let slots = g.turnaround == .one ? [rng.choice([8, 10])] : [8, 10]
                for (k, s) in slots.enumerated() {
                    let t = barStart + s
                    if anticipates(t) { continue }
                    let chord = harmony.chord(at: t)
                    let steps = switch g.turnaround {
                    case .twoUp: k - 1
                    case .twoDown: 1 - k
                    default: 0
                    }
                    var p = voicing(at: t)
                    for _ in 0..<abs(steps) {
                        p = p.map { step($0, steps > 0 ? 1 : -1, root: chord.root, scale: chord.quality.scale) }
                    }
                    events.append(HornEvent(bar: b, slot: s, dur: 1, pitches: p, kind: .stab, level: 1.0, swell: false))
                }
            }
        }

        // One chord at a time: each event stops before the next starts (pads a 16th early),
        // and of two events at the same 16th the later-added one stays.
        events = events.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element)
        for i in events.indices.dropLast() {
            let gap = events[i + 1].time - events[i].time
            events[i].dur = max(1, min(events[i].dur, gap - (events[i].kind == .pad ? 1 : 0)))
        }
        events = events.indices.filter { i in i + 1 >= events.count || events[i + 1].time != events[i].time }
            .map { events[$0] }
        return HornPart(bars: harmony.bars, genes: g, events: events)
    }

    /// The next scale tone up (d = 1) or down (d = -1).
    static func step(_ x: Int, _ d: Int, root: Int, scale: [Int]) -> Int {
        var y = x + d
        while !scale.contains(((y - root) % 12 + 12) % 12) { y += d }
        return y
    }
}
