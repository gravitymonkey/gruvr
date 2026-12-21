import Foundation
import GruvrEngine
import Observation

/// What the controller needs from playback, so tests can run without audio.
@MainActor
public protocol Transport: AnyObject {
    var isPlaying: Bool { get }
    var loop: Bool { get set }
    func start()
    func stop()
}

extension Player: Transport {}

/// Why a batch of commands was refused. Nothing in the batch was applied.
public struct CommandError: Error, Equatable, CustomStringConvertible {
    /// Where the refused command sits in the batch, from 0.
    public var index: Int
    public var command: Command
    public var reason: String

    public var description: String { "Command \(index + 1) (\(command.kind.rawValue)): \(reason)" }
}

/// What a batch did: one plain line per change, e.g. "Tempo 100 → 92 BPM". Commands that
/// changed nothing (setting the tempo it already has) add no line.
public struct Outcome: Equatable, Sendable {
    public var changes: [String]
}

/// The one way to change grüvr (docs/command-layer.md). Owns the document and playback, so
/// transport commands sit beside the rest.
@MainActor
@Observable
public final class Controller {
    nonisolated public static let tempoRange = 40.0...240.0
    nonisolated public static let swingRange = 0.0...0.5
    nonisolated public static let variationRange = 0.0...1.0

    public let doc: GrooveDocument
    @ObservationIgnored public let transport: Transport

    public init(doc: GrooveDocument, transport: Transport) {
        self.doc = doc
        self.transport = transport
    }

    public func perform(_ command: Command) throws(CommandError) -> Outcome {
        try perform([command])
    }

    /// Checks every command first, then applies them all with one regeneration. If any
    /// command is refused, nothing changes.
    @discardableResult
    public func perform(_ commands: [Command]) throws(CommandError) -> Outcome {
        var sim = Simulation(bars: doc.bars, controls: doc.controls)
        for (i, command) in commands.enumerated() {
            if let reason = sim.check(command) {
                throw CommandError(index: i, command: command, reason: reason)
            }
        }
        let changes = doc.holdingGeneration { commands.compactMap(apply) }
        return Outcome(changes: changes)
    }

    // MARK: Applying

    /// Applies one checked command and describes the change, or returns nil if it changed
    /// nothing.
    private func apply(_ command: Command) -> String? {
        switch command {
        case .setProgression(let text):
            let (oldText, oldBars) = (doc.progressionText, doc.bars)
            doc.setProgression(text)
            var lines: [String] = []
            if doc.bars != oldBars { lines.append("Bars \(oldBars) → \(doc.bars)") }
            if doc.progressionText != oldText { lines.append("Chords: \(doc.progressionText)") }
            return lines.isEmpty ? nil : lines.joined(separator: "; ")

        case .setChord(let bar, let beat, let chord):
            let index = (bar - 1) * 4 + (beat - 1)
            let text = chord.trimmingCharacters(in: .whitespaces)
            guard doc.cell(index) != text else { return nil }
            doc.setCell(index, to: text)
            return "Bar \(bar) beat \(beat): \(text.isEmpty ? "cleared" : text)"

        case .setBars(let n):
            let old = doc.bars
            doc.setBars(n)
            return old == n ? nil : "Bars \(old) → \(n)"

        case .setTempo(let bpm):
            let old = doc.tempo
            doc.tempo = bpm
            return old == bpm ? nil : "Tempo \(Self.number(old)) → \(Self.number(bpm)) BPM"

        case .setSwing(let amount):
            let old = doc.swing
            doc.swing = amount
            return old == amount ? nil : "Swing \(Self.percent(old)) → \(Self.percent(amount))"

        case .setKey(let key):
            let old = doc.key
            doc.key = key
            return old == key ? nil : (key.isEmpty ? "Key cleared" : "Key: \(key)")

        case .setVariation(let amount):
            let old = doc.variation
            doc.variation = amount
            return old == amount ? nil : "Variation \(Self.percent(old)) → \(Self.percent(amount))"

        case .setBassStyle(let style):
            guard doc.bassStyle != style else { return nil }
            doc.bassStyle = style
            return "Bass style: \(style?.rawValue.capitalized ?? "Any")"

        case .setHornStyle(let style):
            guard doc.hornStyle != style else { return nil }
            doc.hornStyle = style
            return "Horn style: \(style.title)"

        case .setDrumStyle(let style):
            guard doc.drumStyle != style else { return nil }
            doc.drumStyle = style
            return "Drum style: \(style?.title ?? "Any")"

        case .refresh(let part):
            doc.refresh(part)
            return "New \(part.title.lowercased()) take (\(doc.control(part).history.position))"

        case .refreshAll:
            let parts = Part.allCases.filter { !doc.control($0).locked }
            guard !parts.isEmpty else { return nil }
            doc.refreshAll()
            return "New takes: " + parts.map { "\($0.title.lowercased()) (\(doc.control($0).history.position))" }
                .joined(separator: ", ")

        case .back(let part):
            doc.back(part)
            return "\(part.title) take \(doc.control(part).history.position)"

        case .forward(let part):
            doc.forward(part)
            return "\(part.title) take \(doc.control(part).history.position)"

        case .setLocked(let part, let on):
            guard doc.control(part).locked != on else { return nil }
            doc.setLocked(part, on)
            return "\(part.title) \(on ? "locked" : "unlocked")"

        case .setMuted(let part, let on):
            guard doc.control(part).muted != on else { return nil }
            doc.setMuted(part, on)
            return "\(part.title) \(on ? "muted" : "unmuted")"

        case .setSoloed(let part, let on):
            guard doc.control(part).soloed != on else { return nil }
            doc.setSoloed(part, on)
            return "\(part.title) solo \(on ? "on" : "off")"

        case .play:
            guard !transport.isPlaying else { return nil }
            transport.start()
            return "Playing"

        case .stop:
            guard transport.isPlaying else { return nil }
            transport.stop()
            return "Stopped"

        case .setLoop(let on):
            guard transport.loop != on else { return nil }
            transport.loop = on
            return "Loop \(on ? "on" : "off")"
        }
    }

    /// "92", or "92.5" when it isn't whole.
    static func number(_ x: Double) -> String {
        x == x.rounded() ? String(Int(x)) : String(format: "%g", x)
    }

    static func percent(_ x: Double) -> String { number((x * 100).rounded()) + "%" }
}

// MARK: Checking

/// Tracks what checking needs as the batch goes, so a later command is checked against the
/// earlier ones: "12 bars, then a chord on bar 10" is fine; "back" right after "refresh" is too.
private struct Simulation {
    var bars: Int
    var controls: [Part: PartControls]

    /// Why the command can't be applied at this point in the batch, or nil if it can.
    mutating func check(_ command: Command) -> String? {
        switch command {
        case .setProgression(let text):
            let entries = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            do {
                _ = try HarmonyGrid(barEntries: entries)
            } catch {
                return error.description
            }
            bars = entries.count

        case .setChord(let bar, let beat, let chord):
            guard (1...bars).contains(bar) else { return "Bar \(bar) is outside 1–\(bars)" }
            guard (1...4).contains(beat) else { return "Beat \(beat) is outside 1–4" }
            let text = chord.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                if bar == 1 && beat == 1 { return "Bar 1 beat 1 needs a chord" }
            } else {
                do {
                    _ = try ChordParser.parse(text)
                } catch {
                    return error.description
                }
            }

        case .setBars(let n):
            guard GrooveDocument.barChoices.contains(n) else {
                return "Bars must be one of " + GrooveDocument.barChoices.map(String.init).joined(separator: ", ")
            }
            bars = n

        case .setTempo(let bpm):
            guard Controller.tempoRange.contains(bpm) else { return "Tempo must be from 40 to 240 BPM" }
        case .setSwing(let amount):
            guard Controller.swingRange.contains(amount) else { return "Swing must be from 0 to 0.5" }
        case .setVariation(let amount):
            guard Controller.variationRange.contains(amount) else { return "Variation must be from 0 to 1" }

        case .refresh(let part):
            controls[part]!.history.push(0)
        case .refreshAll:
            for part in Part.allCases where !controls[part]!.locked { controls[part]!.history.push(0) }
        case .back(let part):
            guard controls[part]!.history.canGoBack else { return "\(part.title) has no earlier take" }
            controls[part]!.history.back()
        case .forward(let part):
            guard controls[part]!.history.canGoForward else { return "\(part.title) has no later take" }
            controls[part]!.history.forward()
        case .setLocked(let part, let on):
            controls[part]!.locked = on

        case .setKey, .setBassStyle, .setHornStyle, .setDrumStyle, .setMuted, .setSoloed, .play, .stop, .setLoop:
            break
        }
        return nil
    }
}
