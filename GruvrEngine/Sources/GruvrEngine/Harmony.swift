/// The 16th-note grid (SPEC §2): a position is a bar and a slot 0–15.
public enum Grid {
    public static let slotsPerBar = 16
    public static let beatsPerBar = 4
    public static let slotsPerBeat = 4
}

public enum HarmonyError: Error, Equatable, Sendable, CustomStringConvertible {
    case badLength(Int)
    case noChordOnFirstBeat
    case beatOutOfRange(Int)

    public var description: String {
        switch self {
        case .badLength(let n): "\(n) bars: the length must be a multiple of 4, up to 32"
        case .noChordOnFirstBeat: "Bar 1 needs a chord on beat 1"
        case .beatOutOfRange(let n): "\(n) beats is more than the song holds"
        }
    }
}

/// Chords entered beat by beat; a chord lasts until the next one (SPEC §1, §3).
/// The song loops, so the 16th before the first one is the last 16th of the song.
public struct HarmonyGrid: Equatable, Sendable {
    public let bars: Int
    /// One entry per 16th: the chord in effect there.
    private let perSixteenth: [Chord]

    /// `beats[i]` is the chord typed in beat cell `i` (bar `i / 4`, beat `i % 4`), or nil.
    public init(bars: Int, beats: [Chord?]) throws(HarmonyError) {
        guard bars > 0, bars % 4 == 0, bars <= 32 else { throw .badLength(bars) }
        guard beats.count <= bars * Grid.beatsPerBar else { throw .beatOutOfRange(beats.count) }
        guard let first = beats.first ?? nil else { throw .noChordOnFirstBeat }
        var grid: [Chord] = []
        var current = first
        for beat in 0..<(bars * Grid.beatsPerBar) {
            if beat < beats.count, let c = beats[beat] { current = c }
            grid.append(contentsOf: repeatElement(current, count: Grid.slotsPerBeat))
        }
        self.bars = bars
        self.perSixteenth = grid
    }

    /// One chord per bar, e.g. `["Em7", "A7", "Em7", "A7"]`.
    public init(barChords: [Chord]) throws(HarmonyError) {
        var beats: [Chord?] = []
        for c in barChords { beats += [c, nil, nil, nil] }
        try self.init(bars: barChords.count, beats: beats)
    }

    public var totalSixteenths: Int { perSixteenth.count }

    /// The chord at absolute 16th `t` (wraps around the loop).
    public func chord(at t: Int) -> Chord {
        perSixteenth[((t % totalSixteenths) + totalSixteenths) % totalSixteenths]
    }

    public func chord(bar: Int, slot: Int) -> Chord {
        chord(at: bar * Grid.slotsPerBar + slot)
    }

    /// True where the chord differs from the previous 16th's.
    public func isChange(at t: Int) -> Bool {
        chord(at: t) != chord(at: t - 1)
    }

    /// Whether the harmony ever changes.
    public var hasChanges: Bool {
        (0..<totalSixteenths).contains { isChange(at: $0) }
    }
}

public enum HarmonyEntryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A chord that didn't parse; `bar` and `beat` count from 1.
    case chord(bar: Int, beat: Int, ChordParseError)
    /// A bar needs 1, 2 or 4 entries.
    case beatCount(bar: Int, count: Int)
    case harmony(HarmonyError)

    public var description: String {
        switch self {
        case .chord(let bar, let beat, let e): "Bar \(bar), beat \(beat): \(e)"
        case .beatCount(let bar, let n): "Bar \(bar): \(n) entries; use 1 (whole bar), 2 (beats 1 and 3) or 4 (each beat)"
        case .harmony(let e): "\(e)"
        }
    }
}

extension HarmonyGrid {
    /// Chords entered bar by bar, in 4/4 (SPEC §1).
    ///
    /// Each string is one bar. A blank bar keeps the chord before it. One chord fills the
    /// bar; two land on beats 1 and 3; four give each beat, with `.` or `-` to hold:
    /// `["G", "", "Cm", "Dm7 . G7 ."]`.
    public init(barEntries: [String]) throws(HarmonyEntryError) {
        var beats: [Chord?] = []
        for (i, bar) in barEntries.enumerated() {
            let tokens = bar.split(whereSeparator: \.isWhitespace).map(String.init)
            let positions: [Int]
            switch tokens.count {
            case 0: positions = []
            case 1: positions = [0]
            case 2: positions = [0, 2]
            case 4: positions = [0, 1, 2, 3]
            default: throw .beatCount(bar: i + 1, count: tokens.count)
            }
            var cells = [Chord?](repeating: nil, count: Grid.beatsPerBar)
            for (token, beat) in zip(tokens, positions) where token != "." && token != "-" {
                do {
                    cells[beat] = try ChordParser.parse(token)
                } catch {
                    throw .chord(bar: i + 1, beat: beat + 1, error)
                }
            }
            beats += cells
        }
        do {
            try self.init(bars: barEntries.count, beats: beats)
        } catch {
            throw .harmony(error)
        }
    }

    /// The same, from one line with bars split by `|`: `"G | | Cm | Dm7 . G7 ."`.
    public init(text: String) throws(HarmonyEntryError) {
        try self.init(barEntries: text.split(separator: "|", omittingEmptySubsequences: false).map(String.init))
    }
}
