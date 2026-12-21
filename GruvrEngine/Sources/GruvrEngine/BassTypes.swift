/// Bass style parameters (SPEC §4.1, `STYLES` and `STYLE_W` in funkbass.py). Tuned values.
public enum BassStyle: String, Codable, Sendable, CaseIterable {
    case sparse, finger, slap, chromatic

    public struct Params: Sendable {
        public let density: Double
        public let ghost: Double
        public let pop: Double
        public let approach: Double
        public let legato: Double
        public let samplingWeight: Double
    }

    public var params: Params {
        switch self {
        case .sparse: Params(density: 0.65, ghost: 0.28, pop: 0.25, approach: 0.4, legato: 0.10, samplingWeight: 0.61)
        case .finger: Params(density: 0.85, ghost: 0.22, pop: 0.10, approach: 0.6, legato: 0.12, samplingWeight: 0.71)
        case .slap: Params(density: 0.85, ghost: 0.30, pop: 0.30, approach: 0.5, legato: 0.05, samplingWeight: 0.43)
        case .chromatic: Params(density: 0.95, ghost: 0.22, pop: 0.15, approach: 0.9, legato: 0.10, samplingWeight: 0.60)
        }
    }

    /// Onset-count range of the rhythm cell (SPEC §4.2): 3–6 for sparse, 4–7 otherwise.
    var onsetRange: ClosedRange<Int> { params.density < 0.8 ? 3...6 : 4...7 }

    /// "Any" in the style menu: sample by `samplingWeight`.
    public static func sample(using rng: inout SeededRNG) -> BassStyle {
        rng.weighted(allCases.map { ($0, $0.params.samplingWeight) })
    }
}

public enum BassNoteKind: String, Codable, Sendable {
    case note, pop, ghost
}

public struct BassNote: Codable, Equatable, Sendable {
    public var bar: Int
    public var slot: Int
    public var kind: BassNoteKind
    /// MIDI pitch, nil for ghost (muted) notes.
    public var pitch: Int?
    /// Length in 16ths.
    public var dur: Int
    /// MIDI pitch of the chord root this note was placed against.
    public var root: Int

    public init(bar: Int, slot: Int, kind: BassNoteKind, pitch: Int?, dur: Int, root: Int) {
        self.bar = bar
        self.slot = slot
        self.kind = kind
        self.pitch = pitch
        self.dur = dur
        self.root = root
    }

    public var time: Int { bar * Grid.slotsPerBar + slot }
    public var isPitched: Bool { kind != .ghost }
}

public enum FillType: String, Codable, Sendable, CaseIterable {
    case runUp = "run_up"
    case runDown = "run_down"
    case enclosure
    case chromaticRun = "chromatic_run"
}

/// A bass line over a whole section: one or more 4-bar phrases, looped.
public struct BassLine: Codable, Equatable, Sendable {
    public var bars: Int
    public var style: BassStyle
    /// Each 4-bar phrase's turnaround, or nil where the riff runs on without one.
    public var fills: [FillType?]
    public var lateShifts: Int
    public var earlyShifts: Int
    public var notes: [BassNote]

    public init(bars: Int, style: BassStyle, fills: [FillType?], lateShifts: Int, earlyShifts: Int = 0, notes: [BassNote]) {
        self.bars = bars
        self.style = style
        self.fills = fills
        self.lateShifts = lateShifts
        self.earlyShifts = earlyShifts
        self.notes = notes
    }

    public static let phraseBars = 4
    public var phrases: Int { bars / Self.phraseBars }
    /// The bars that end in a fill.
    public var fillBars: [Int] { fills.indices.filter { fills[$0] != nil }.map { $0 * Self.phraseBars + 3 } }
    public var length: Int { bars * Grid.slotsPerBar }
}
