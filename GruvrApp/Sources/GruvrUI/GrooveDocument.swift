import Foundation
import GruvrEngine
import Observation

/// The horn style menu (SPEC §1): Any, Stabs, Call-and-response, Chords + punch.
public enum HornStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case any, stabs, call, punch
    public var id: String { rawValue }

    public var form: HornForm? {
        switch self {
        case .any: nil
        case .stabs: .stabs
        case .call: .call
        case .punch: .padPunch
        }
    }

    public var title: String {
        switch self {
        case .any: "Any"
        case .stabs: "Stabs"
        case .call: "Call-and-response"
        case .punch: "Chords + punch"
        }
    }
}

/// The parts as generated: everything the piano roll and playback need.
public struct Arrangement: Equatable, Sendable {
    public var harmony: HarmonyGrid
    public var bass: BassLine
    public var bassScore: Double
    public var horns: HornPart
    public var drums: DrumPart
}

/// One song section: settings, chords and each part's takes. Parts are regenerated from
/// their seeds whenever an input changes. Horns and drums follow the bass (they offset it,
/// lock the kick to it and rest during its fill), so a new bass take re-derives them from
/// their own unchanged seeds.
@MainActor
@Observable
public final class GrooveDocument {
    nonisolated public static let barChoices = [4, 8, 12, 16, 20, 24, 28, 32]

    // MARK: Settings
    /// Tempo and swing change only playback and export, not the notes.
    public var tempo: Double = 100 { didSet { if tempo != oldValue { revision += 1 } } }
    public var swing: Double = 0 { didSet { if swing != oldValue { revision += 1 } } }
    public var key: String = ""
    /// How far parts stray from repeating the 4-bar riff (SPEC §4.10).
    public var variation: Double = Variation.default { didSet { if variation != oldValue { regenerate() } } }
    public private(set) var bars: Int

    // MARK: Chords
    /// One cell per beat: `bars * 4`. Blank cells keep the chord before them.
    public private(set) var cells: [String]
    /// Parse errors by cell index.
    public private(set) var cellErrors: [Int: String] = [:]
    /// Why the chords can't be used as a whole, e.g. nothing on bar 1 beat 1.
    public private(set) var harmonyError: String?
    public private(set) var harmony: HarmonyGrid?

    // MARK: Parts
    public var bassStyle: BassStyle? = nil { didSet { if bassStyle != oldValue { regenerate() } } }
    public var hornStyle: HornStyle = .any { didSet { if hornStyle != oldValue { regenerate() } } }
    /// `nil` is "Any".
    public var drumStyle: DrumStyle? = nil { didSet { if drumStyle != oldValue { regenerate() } } }
    public private(set) var controls: [Part: PartControls]

    // MARK: Output
    public private(set) var arrangement: Arrangement?
    public private(set) var isGenerating = false
    /// Bumped by every generation that lands and every tempo or swing change, so playback
    /// knows to reload.
    public private(set) var revision = 0

    private let newSeed: () -> UInt64
    private var generation = 0
    private var pending: Task<Void, Never>?
    /// While above 0, changes don't regenerate; the last hold to end regenerates once.
    private var holds = 0
    private var regenerateWhenReleased = false
    /// How many generations have started (tests check a batch regenerates once).
    var generationsStarted: Int { generation }

    /// `seeds` picks seeds for new takes (tests pass a fixed sequence).
    public init(bars: Int = 8, progression: String = "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7",
                seeds: @escaping () -> UInt64 = { UInt64.random(in: 1...999_999) }) {
        self.bars = bars
        self.newSeed = seeds
        cells = Array(repeating: "", count: bars * 4)
        controls = Dictionary(uniqueKeysWithValues: Part.allCases.map { ($0, PartControls(seed: seeds())) })
        setProgression(progression)
    }

    // MARK: Chord entry

    public func setCell(_ index: Int, to text: String) {
        guard cells.indices.contains(index), cells[index] != text else { return }
        cells[index] = text
        reparse()
    }

    /// Fills the grid from bar text, e.g. `"G | | Cm | Dm7 . G7 ."`, and sets the length to
    /// match. Returns an error message instead if the text doesn't parse.
    @discardableResult
    public func setProgression(_ text: String) -> String? {
        let barTexts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        do {
            _ = try HarmonyGrid(barEntries: barTexts)
        } catch {
            return error.description
        }
        bars = barTexts.count
        var newCells: [String] = []
        for bar in barTexts {
            let tokens = bar.split(whereSeparator: \.isWhitespace).map(String.init)
                .map { $0 == "." || $0 == "-" ? "" : $0 }
            switch tokens.count {
            case 1: newCells += [tokens[0], "", "", ""]
            case 2: newCells += [tokens[0], "", tokens[1], ""]
            case 4: newCells += tokens
            default: newCells += ["", "", "", ""]
            }
        }
        cells = newCells
        reparse()
        return nil
    }

    /// Changes the length. New bars start blank, so they keep the last chord.
    public func setBars(_ n: Int) {
        guard Self.barChoices.contains(n), n != bars else { return }
        if n > bars {
            cells += Array(repeating: "", count: (n - bars) * 4)
        } else {
            cells = Array(cells.prefix(n * 4))
        }
        bars = n
        reparse()
    }

    /// A cell's text, or "" past the end. Views for removed bars can redraw once after the
    /// length shrinks, so they must not index `cells` directly.
    public func cell(_ index: Int) -> String {
        cells.indices.contains(index) ? cells[index] : ""
    }

    /// The chord sounding in a cell: typed there or carried from before. For greyed hints.
    public func chordInEffect(at index: Int) -> String? {
        guard let harmony, cells.indices.contains(index) else { return nil }
        return harmony.chord(at: index * 4).symbol
    }

    /// A text form of the grid, for the progression field: `"Em7 | A7 | Em7 A7"`.
    public var progressionText: String {
        (0..<bars).map { b in
            let beats = Array(cells[b * 4..<b * 4 + 4])
            let filled = beats.enumerated().filter { !$0.element.isEmpty }.map(\.offset)
            if filled.isEmpty { return "" }
            if filled == [0] { return beats[0] }
            if Set(filled).isSubset(of: [0, 2]) { return [beats[0], beats[2]].map { $0.isEmpty ? "." : $0 }.joined(separator: " ") }
            return beats.map { $0.isEmpty ? "." : $0 }.joined(separator: " ")
        }.joined(separator: " | ")
    }

    private func reparse() {
        var errors: [Int: String] = [:]
        var chords: [Chord?] = []
        for (i, text) in cells.enumerated() {
            let t = text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { chords.append(nil); continue }
            do {
                chords.append(try ChordParser.parse(t))
            } catch {
                errors[i] = error.description
                chords.append(nil)
            }
        }
        cellErrors = errors
        do {
            harmony = try HarmonyGrid(bars: bars, beats: chords)
            harmonyError = nil
        } catch {
            harmony = nil
            harmonyError = error.description
        }
        if errors.isEmpty, harmony != nil { regenerate() }
    }

    // MARK: Parts

    public func control(_ part: Part) -> PartControls { controls[part]! }

    public func refresh(_ part: Part) {
        controls[part]!.history.push(newSeed())
        regenerate()
    }

    /// Refreshes every part that isn't locked.
    public func refreshAll() {
        for part in Part.allCases where !controls[part]!.locked {
            controls[part]!.history.push(newSeed())
        }
        regenerate()
    }

    public func back(_ part: Part) {
        guard controls[part]!.history.canGoBack else { return }
        controls[part]!.history.back()
        regenerate()
    }

    public func forward(_ part: Part) {
        guard controls[part]!.history.canGoForward else { return }
        controls[part]!.history.forward()
        regenerate()
    }

    public func setLocked(_ part: Part, _ on: Bool) { controls[part]!.locked = on }
    public func setMuted(_ part: Part, _ on: Bool) { controls[part]!.muted = on }
    public func setSoloed(_ part: Part, _ on: Bool) { controls[part]!.soloed = on }

    /// Whether a part is heard, after mute and solo.
    public func isAudible(_ part: Part) -> Bool {
        let anySolo = controls.values.contains { $0.soloed }
        let c = controls[part]!
        return anySolo ? c.soloed : !c.muted
    }

    public var settings: SongSettings { SongSettings(tempo: tempo, swing: swing, key: key) }

    /// Replaces the chords, length and every part's takes and switches at once (for
    /// `restore`; the caller has checked they fit together).
    func replaceChordsAndControls(bars: Int, cells: [String], controls: [Part: PartControls]) {
        self.bars = bars
        self.cells = cells
        self.controls = controls
        reparse()
    }

    /// Runs `body` with generation held, then regenerates once if anything asked to.
    func holdingGeneration<T>(_ body: () throws -> T) rethrows -> T {
        holds += 1
        defer {
            holds -= 1
            if holds == 0, regenerateWhenReleased {
                regenerateWhenReleased = false
                regenerate()
            }
        }
        return try body()
    }

    // MARK: Generation

    /// What a generation needs, captured on the main actor.
    struct Inputs: Sendable {
        var harmony: HarmonyGrid
        var bassStyle: BassStyle?
        var hornForm: HornForm?
        var drumStyle: DrumStyle?
        var variation: Double
        var bassSeed: UInt64
        var hornSeed: UInt64
        var drumSeed: UInt64
    }

    /// The first drum take is the style's plain pattern (for Any and Tight, the tested
    /// default, SPEC §6); refreshes vary it.
    nonisolated static func generate(_ i: Inputs, firstDrumSeed: UInt64) -> Arrangement {
        let take = BassGenerator.take(harmony: i.harmony, style: i.bassStyle, seed: i.bassSeed, variation: i.variation)
        let horns = HornGenerator.part(harmony: i.harmony, bass: take.line, form: i.hornForm,
                                       variation: i.variation, seed: i.hornSeed)
        let drums = i.drumSeed == firstDrumSeed ? DrumGenerator.standard(bass: take.line, style: i.drumStyle ?? .tight)
                                               : DrumGenerator.take(bass: take.line, style: i.drumStyle, seed: i.drumSeed)
        return Arrangement(harmony: i.harmony, bass: take.line, bassScore: take.score, horns: horns, drums: drums)
    }

    private func regenerate() {
        if holds > 0 { regenerateWhenReleased = true; return }
        guard let harmony, cellErrors.isEmpty else { return }
        let inputs = Inputs(harmony: harmony, bassStyle: bassStyle, hornForm: hornStyle.form, drumStyle: drumStyle, variation: variation,
                            bassSeed: controls[.bass]!.history.current, hornSeed: controls[.horns]!.history.current,
                            drumSeed: controls[.drums]!.history.current)
        let firstDrum = controls[.drums]!.history.seeds[0]
        generation += 1
        let mine = generation
        isGenerating = true
        pending?.cancel()
        pending = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Self.generate(inputs, firstDrumSeed: firstDrum)
            }.value
            guard let self, mine == self.generation else { return }
            self.arrangement = result
            self.isGenerating = false
            self.revision += 1
        }
    }

    /// Waits for the latest generation (for tests and export).
    public func settle() async {
        while let task = pending {
            await task.value
            if task == pending { break }
        }
    }
}
