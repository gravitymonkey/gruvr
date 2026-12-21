import Foundation
import GruvrCommands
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

    /// How many batches undo reaches back.
    public static let undoLimit = 100

    public let doc: GrooveDocument
    @ObservationIgnored public let transport: Transport

    /// One undoable batch: the document as it was on the other side of it, and what the
    /// batch changed.
    public struct Step: Equatable, Sendable {
        public var state: DocumentState
        public var changes: [String]
    }

    /// The window's undo manager. When set, each undoable batch is registered with it, so
    /// the Edit menu's Undo and Redo (⌘Z, ⇧⌘Z) step through batches, while a text field
    /// being typed in keeps its own undo. Tests leave it nil.
    @ObservationIgnored public weak var undoManager: UndoManager?

    /// Why the panel's last command was refused, until one goes through.
    public private(set) var refusal: String?

    /// A short message for the panel about a change that came from elsewhere, such as an AI
    /// over MCP. The panel shows it for a few seconds.
    public struct Notice: Equatable, Sendable {
        public var text: String
        /// Tells two notices with the same text apart, so each gets its full time on screen.
        public var serial: Int
    }

    public private(set) var notice: Notice?
    @ObservationIgnored private var noticeSerial = 0

    public func announce(_ text: String) {
        noticeSerial += 1
        notice = Notice(text: text, serial: noticeSerial)
    }

    /// Clears the notice if it's still the one shown.
    public func clearNotice(_ serial: Int) {
        if notice?.serial == serial { notice = nil }
    }

    public private(set) var undoStack: [Step] = []
    public private(set) var redoStack: [Step] = []
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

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
        let before = doc.state
        var changes: [String] = []
        var documentChanges: [String] = []
        doc.holdingGeneration {
            for command in commands {
                guard let line = apply(command) else { continue }
                changes.append(line)
                if !command.isTransport { documentChanges.append(line) }
            }
        }
        // Play, stop and loop aren't undoable, so a batch of only those records nothing.
        if doc.state != before {
            undoStack.append(Step(state: before, changes: documentChanges))
            if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
            redoStack.removeAll()
            if let undoManager { link(undoManager, name: Self.actionName(documentChanges), undoing: true) }
        }
        return Outcome(changes: changes)
    }

    /// Performs commands from the panel: a refusal is kept in `refusal` for the panel to
    /// show, and also returned for a control that shows it in place.
    @discardableResult
    public func send(_ commands: Command...) -> CommandError? {
        do {
            try perform(commands)
            refusal = nil
            return nil
        } catch {
            refusal = error.reason
            return error
        }
    }

    /// Registers one undo (or redo) with the window's undo manager. Running it registers the
    /// opposite, so the menu can go back and forth.
    private func link(_ manager: UndoManager, name: String, undoing: Bool) {
        // A click or key press already has a group open. A change from elsewhere (the MCP
        // link) doesn't, so open one just around this registration: a whole batch is then
        // one undo, and a batch that changes nothing leaves no empty group behind. Automatic
        // grouping is off meanwhile: with it on, opening a group also opens an outer one that
        // only the next click or key press closes, so every AI change until then would pile
        // into one undo.
        let ownGroup = manager.groupingLevel == 0
        let byEvent = manager.groupsByEvent
        if ownGroup {
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
        }
        manager.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated {
                guard (undoing ? controller.undo() : controller.redo()) != nil else { return }
                controller.link(manager, name: name, undoing: !undoing)
            }
        }
        manager.setActionName(name)
        if ownGroup {
            manager.endUndoGrouping()
            manager.groupsByEvent = byEvent
        }
    }

    /// The menu's name for a batch: its one change, or a count.
    static func actionName(_ changes: [String]) -> String {
        changes.count == 1 ? changes[0] : "\(changes.count) Changes"
    }

    // MARK: Undo

    /// Puts the document back as it was before the last batch. Returns what was undone, or
    /// nil if there was nothing to undo.
    @discardableResult
    public func undo() -> Outcome? {
        guard let step = undoStack.popLast() else { return nil }
        redoStack.append(Step(state: doc.state, changes: step.changes))
        restore(step.state)
        return Outcome(changes: step.changes.map { "Undo: \($0)" })
    }

    /// Reapplies the last undone batch.
    @discardableResult
    public func redo() -> Outcome? {
        guard let step = redoStack.popLast() else { return nil }
        undoStack.append(Step(state: doc.state, changes: step.changes))
        restore(step.state)
        return Outcome(changes: step.changes.map { "Redo: \($0)" })
    }

    /// For the Edit menu, e.g. "Undo Tempo 100 → 92 BPM".
    public var undoTitle: String? { undoStack.last.map { Self.menuTitle("Undo", $0) } }
    public var redoTitle: String? { redoStack.last.map { Self.menuTitle("Redo", $0) } }

    private static func menuTitle(_ verb: String, _ step: Step) -> String {
        step.changes.isEmpty ? verb : "\(verb) \(actionName(step.changes))"
    }

    /// Snapshots on the stacks came from this document, so they always restore.
    private func restore(_ state: DocumentState) {
        do {
            try doc.restore(state)
        } catch {
            assertionFailure("An undo snapshot failed to restore: \(error)")
        }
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

        case .setHornVoicing(let voicing):
            guard doc.hornVoicing != voicing else { return nil }
            doc.hornVoicing = voicing
            return "Horn voicing: \(voicing?.title ?? "Any")"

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

    static func number(_ x: Double) -> String { NumberText.plain(x) }
    static func percent(_ x: Double) -> String { NumberText.percent(x) }
}

// MARK: Checking

/// Tracks what checking needs as the batch goes, so a later command is checked against the
/// earlier ones: "12 bars, then a chord on bar 10" is fine; "back" right after "refresh" is too.
private struct Simulation {
    var bars: Int
    var controls: [Part: PartControls]

    /// "40 to 240", for refusals.
    private func range(_ r: ClosedRange<Double>) -> String {
        "\(NumberText.plain(r.lowerBound)) to \(NumberText.plain(r.upperBound))"
    }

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
            guard Limits.bars.contains(n) else {
                return "Bars must be one of " + Limits.bars.map(String.init).joined(separator: ", ")
            }
            bars = n

        case .setTempo(let bpm):
            guard Limits.tempo.contains(bpm) else { return "Tempo must be from \(range(Limits.tempo)) BPM" }
        case .setSwing(let amount):
            guard Limits.swing.contains(amount) else { return "Swing must be from \(range(Limits.swing))" }
        case .setVariation(let amount):
            guard Limits.variation.contains(amount) else { return "Variation must be from \(range(Limits.variation))" }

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

        case .setKey, .setBassStyle, .setHornStyle, .setHornVoicing, .setDrumStyle, .setMuted, .setSoloed, .play, .stop, .setLoop:
            break
        }
        return nil
    }
}
