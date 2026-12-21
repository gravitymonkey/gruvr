/// GM percussion keys (SPEC §2).
public enum DrumHit: String, Codable, Sendable, CaseIterable {
    case kick, snare, closedHat, openHat

    public var key: Int {
        switch self {
        case .kick: 36
        case .snare: 38
        case .closedHat: 42
        case .openHat: 46
        }
    }
}

public struct DrumNote: Equatable, Codable, Sendable {
    public var bar: Int
    public var slot: Int
    public var hit: DrumHit
    public var velocity: Int

    public var time: Int { bar * Grid.slotsPerBar + slot }
}

/// Which closed-hat 8ths are accented.
public enum HatAccent: String, Codable, Sendable, CaseIterable {
    case downbeats    // the tested default: beats loud, the "and"s soft
    case backbeat     // 2 and 4
    case offbeats     // the "and"s
    case even         // no accents
}

/// Drum styles (Jason, 2026-12-21: "make up some options for the drum styles"). Only
/// `tight` came from the listening tests; the rest are untested by ear.
public enum DrumStyle: String, Codable, Sendable, CaseIterable {
    /// The tested pattern (SPEC §6).
    case tight
    /// Closed 16th hats, the in-between 16ths soft.
    case sixteenths
    /// The tested pattern plus soft snare ghost notes, the same in every bar.
    case ghostNotes = "ghost_notes"
    /// One snare, on beat 3.
    case halfTime = "half_time"
    /// Kick on every beat, open hats on the "and"s.
    case fourOnTheFloor = "four_on_the_floor"
    /// Quarter-note hats, no open hat, at most one extra kick.
    case sparse

    public var title: String {
        switch self {
        case .tight: "Tight"
        case .sixteenths: "16th hats"
        case .ghostNotes: "Ghost notes"
        case .halfTime: "Half-time"
        case .fourOnTheFloor: "Four on the floor"
        case .sparse: "Sparse"
        }
    }

    /// "Any" leans on the tested pattern.
    static let samplingWeights: [(DrumStyle, Double)] = [
        (.tight, 3), (.sixteenths, 1), (.ghostNotes, 1), (.halfTime, 1), (.fourOnTheFloor, 1), (.sparse, 1),
    ]
}

public struct DrumPart: Equatable, Codable, Sendable {
    public var bars: Int
    public var style: DrumStyle
    public var accent: HatAccent
    /// Phrase-end bars with a snare fill.
    public var fillBars: [Int]
    public var notes: [DrumNote]
}

/// Drums from the drum tests (SPEC §6, `default_drums` in funkbass.py): kick on the one plus
/// up to two of the bass's onsets per bar from slots 3, 6, 7, 10, 11 and 14; snare on 2 and 4,
/// dead on time, no ghost notes; closed 8th hats; open hat on the "and" of 4. Other styles
/// vary that (§6.1).
public enum DrumGenerator {
    static let kickSlots = [3, 6, 7, 10, 11, 14]
    /// Where ghost-note snares may go: the "e"s and "a"s around the backbeat.
    static let ghostSlots = [3, 7, 9, 11, 15]
    static let ghostVelocity = 40

    /// A style's defaults: downbeat accents, the first bass onsets for the kick, no fill.
    /// For `tight` (the default) these are the tested defaults exactly.
    public static func standard(bass: BassLine, style: DrumStyle = .tight) -> DrumPart {
        build(bass: bass, style: style, accent: .downbeats, fillBars: [], ghosts: [7, 15]) { candidates, _ in
            Array(candidates.prefix(2))
        }
    }

    /// "Refresh drums": varies the kick's extra hits (still from the bass's onsets), the hat
    /// accents and, rarely, a snare fill where the bass has one. Mostly it stays near the
    /// defaults, and one kick choice per bass rhythm keeps the riff repeating. A `nil` style
    /// is "Any": it picks one, mostly `tight`.
    public static func take(bass: BassLine, style: DrumStyle? = .tight, seed: UInt64) -> DrumPart {
        var rng = SeededRNG(seed: seed ^ 0x4452_554D_4452_554D)   // salted, as for horns
        var styleRNG = SeededRNG(seed: seed ^ 0x5354_594C_4553_5459)
        let style = style ?? styleRNG.weighted(DrumStyle.samplingWeights)
        let accent = rng.weighted([(HatAccent.downbeats, 3.0), (.backbeat, 1), (.offbeats, 1), (.even, 1)])
        // Only where the bass has a fill, so the section's end (or a mid-section turnaround).
        let fills = bass.fillBars.filter { _ in rng.unit() < 0.15 }
        let ghosts = style == .ghostNotes ? rng.sample(ghostSlots, rng.choice([2, 2, 3])).sorted() : []
        // One kick choice for the motif, reused by every bar that has the same candidates.
        var chosen: [[Int]: [Int]] = [:]
        return build(bass: bass, style: style, accent: accent, fillBars: fills, ghosts: ghosts) { candidates, _ in
            if let c = chosen[candidates] { return c }
            let k = min(candidates.count, rng.choice([1, 2, 2]))
            let c = rng.sample(candidates, k).sorted()
            chosen[candidates] = c
            return c
        }
    }

    static func build(bass: BassLine, style: DrumStyle, accent: HatAccent, fillBars: [Int], ghosts: [Int],
                      kicks: (_ candidates: [Int], _ bar: Int) -> [Int]) -> DrumPart {
        let onsets = Set(bass.notes.filter(\.isPitched).map(\.time))
        var notes: [DrumNote] = []
        for b in 0..<bass.bars {
            let fill = fillBars.contains(b)
            func add(_ slot: Int, _ hit: DrumHit, _ velocity: Int) {
                notes.append(DrumNote(bar: b, slot: slot, hit: hit, velocity: velocity))
            }

            // Kick
            let candidates = kickSlots.filter { onsets.contains(b * 16 + $0) }
            switch style {
            case .fourOnTheFloor:
                for s in [0, 4, 8, 12] { add(s, .kick, s == 0 ? 112 : 104) }
            case .sparse:
                for s in [0] + kicks(candidates, b).prefix(1) { add(s, .kick, s == 0 ? 112 : 100) }
            default:
                for s in [0] + kicks(candidates, b) { add(s, .kick, s == 0 ? 112 : 100) }
            }

            // Snare
            if style == .halfTime {
                add(8, .snare, 112)
            } else {
                for s in [4, 12] { add(s, .snare, 108) }
            }
            for s in ghosts where !(fill && s >= 13) { add(s, .snare, ghostVelocity) }
            if fill {
                for (s, v) in [(13, 70), (14, 84), (15, 98)] { add(s, .snare, v) }
            }

            // Hats. A fill bar drops everything from slot 13, so the snare roll stands alone.
            switch style {
            case .sixteenths:
                for s in 0..<16 where !(fill && s >= 13) {
                    if s == 14 { add(s, .openHat, 88) }
                    else { add(s, .closedHat, s % 2 == 0 ? hatVelocity(s, accent) : 50) }
                }
            case .fourOnTheFloor:
                for s in stride(from: 0, to: 16, by: 2) where !(fill && s >= 13) {
                    if s % 4 == 0 { add(s, .closedHat, 70) } else { add(s, .openHat, 90) }
                }
            case .sparse:
                for s in [0, 4, 8, 12] { add(s, .closedHat, hatVelocity(s, accent)) }
            case .tight, .ghostNotes, .halfTime:
                for s in stride(from: 0, to: 16, by: 2) {
                    if s == 14 && !fill {
                        add(s, .openHat, 88)
                    } else if s != 14 {
                        add(s, .closedHat, hatVelocity(s, accent))
                    }
                }
            }
        }
        notes.sort { ($0.time, $0.hit.key) < ($1.time, $1.hit.key) }
        return DrumPart(bars: bass.bars, style: style, accent: accent, fillBars: fillBars, notes: notes)
    }

    static func hatVelocity(_ slot: Int, _ accent: HatAccent) -> Int {
        let loud = 92, soft = 66
        switch accent {
        case .downbeats: return slot % 4 == 0 ? loud : soft
        case .backbeat: return slot == 4 || slot == 12 ? loud : soft
        case .offbeats: return slot % 4 == 2 ? loud : soft
        case .even: return 78
        }
    }
}
