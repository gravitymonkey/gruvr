import Foundation
import GruvrCommands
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
                    style: style(part), voicing: part == .horns ? doc.hornVoicing?.rawValue ?? "any" : nil,
                    take: c.history.index + 1, takes: c.history.seeds.count,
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
