import Foundation
import GruvrEngine

extension Arrangement {
    /// One line on how a part came out, e.g. "slap · fill bar 8 chromatic run · laid back".
    /// The panel shows it under each part, and the state report gives it to an AI.
    public func summary(of part: Part) -> String {
        switch part {
        case .bass:
            let fills = zip(bass.fillBars, bass.fills.compactMap { $0 })
                .map { "bar \($0 + 1) \($1.rawValue.replacingOccurrences(of: "_", with: " "))" }
            return "\(bass.style.rawValue) · fill \(fills.joined(separator: ", "))"
                + (bass.lateShifts > 0 ? " · laid back" : "")
        case .horns:
            let g = horns.genes
            return "\(HornStyle.allCases.first { $0.form == g.form }?.title ?? "Pads") · \(g.voicing.rawValue) voicing"
                + (g.emphasis ? " · lands with the bass" : "")
        case .drums:
            return "\(drums.style.title) · \(drums.accent.rawValue) hat accents"
                + (drums.fillBars.isEmpty ? "" : " · snare fill bar \(drums.fillBars.map { "\($0 + 1)" }.joined(separator: ", "))")
        }
    }
}

/// The current state for an AI to read alongside a request (docs/command-layer.md, step
/// 6). Values use the same names and units as the commands, so what it reads here is what
/// it can send back: `swing` 0–0.5, styles as `"half_time"` or `"any"`.
public struct StateReport: Codable, Equatable, Sendable {
    public struct PartState: Codable, Equatable, Sendable {
        /// As in `set_bass_style` and the others; `"any"` lets each take pick.
        public var style: String
        /// Which take is current, from 1, of how many.
        public var take: Int
        public var takes: Int
        public var locked: Bool
        public var muted: Bool
        public var soloed: Bool
        /// How the current take came out; nil while there are no notes.
        public var summary: String?
    }

    public var tempo: Double
    public var swing: Double
    public var key: String
    public var variation: Double
    public var bars: Int
    /// The chords as `set_progression` text, e.g. "Em7 | A7 | Em7 | A7 Bb7".
    public var chords: String
    /// What's wrong with the chords, if anything; while there is, the notes are the last
    /// ones that worked.
    public var chordProblems: [String]
    public var parts: [String: PartState]
    public var playing: Bool
    public var loop: Bool
    /// What ⌘Z would take back, e.g. "Tempo 100 → 92 BPM".
    public var lastChange: String?
}

extension Controller {
    public var stateReport: StateReport {
        let a = doc.arrangement
        func style(_ part: Part) -> String {
            switch part {
            case .bass: doc.bassStyle?.rawValue ?? "any"
            case .horns: doc.hornStyle.rawValue
            case .drums: doc.drumStyle?.rawValue ?? "any"
            }
        }
        var problems = doc.cellErrors.sorted { $0.key < $1.key }
            .map { "Bar \($0.key / 4 + 1) beat \($0.key % 4 + 1): \($0.value)" }
        if let error = doc.harmonyError { problems.append(error) }
        return StateReport(
            tempo: doc.tempo, swing: doc.swing, key: doc.key, variation: doc.variation,
            bars: doc.bars, chords: doc.progressionText, chordProblems: problems,
            parts: Dictionary(uniqueKeysWithValues: Part.allCases.map { part in
                let c = doc.control(part)
                return (part.rawValue, StateReport.PartState(
                    style: style(part), take: c.history.index + 1, takes: c.history.seeds.count,
                    locked: c.locked, muted: c.muted, soloed: c.soloed, summary: a?.summary(of: part)))
            }),
            playing: transport.isPlaying, loop: transport.loop,
            lastChange: undoStack.last.map { Self.actionName($0.changes) })
    }

    /// `stateReport` as sorted, indented JSON.
    public func stateJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(stateReport)) ?? Data(), as: UTF8.self)
    }
}
