import Foundation
import GruvrCommands
import GruvrEngine
import Testing
@testable import GruvrUI

@MainActor @Suite struct UndoTests {
    private func make() -> (Controller, GrooveDocument, FakeTransport) {
        var next: UInt64 = 0
        let doc = GrooveDocument(seeds: { next += 1; return next })
        let transport = FakeTransport()
        return (Controller(doc: doc, transport: transport), doc, transport)
    }

    @Test func undoRestoresTheBatchAndRedoReappliesIt() async throws {
        let (c, doc, _) = make()
        await doc.settle()
        let start = (doc.state, doc.arrangement)

        try c.perform([.setBars(12), .refresh(.bass), .setDrumStyle(.halfTime), .setTempo(90)])
        await doc.settle()
        let after = (doc.state, doc.arrangement)

        #expect(c.undo() == Outcome(changes: ["Undo: Bars 8 → 12", "Undo: New bass take (2 / 2)",
                                              "Undo: Drum style: Half-time", "Undo: Tempo 100 → 90 BPM"]))
        await doc.settle()
        #expect(doc.state == start.0 && doc.arrangement == start.1)

        #expect(c.redo()?.changes.first == "Redo: Bars 8 → 12")
        await doc.settle()
        #expect(doc.state == after.0 && doc.arrangement == after.1)
    }

    @Test func undoGoesBackOneBatchAtATime() throws {
        let (c, doc, _) = make()
        try c.perform(.setTempo(90))
        try c.perform([.setSwing(0.2), .setKey("E MIN")])
        try c.perform(.setMuted(.drums, true))

        c.undo()
        #expect(!doc.control(.drums).muted && doc.swing == 0.2)
        c.undo()
        #expect(doc.swing == 0 && doc.key == "" && doc.tempo == 90)
        c.undo()
        #expect(doc.tempo == 100)
        #expect(!c.canUndo && c.undo() == nil)

        c.redo(); c.redo(); c.redo()
        #expect(doc.tempo == 90 && doc.swing == 0.2 && doc.control(.drums).muted)
        #expect(!c.canRedo && c.redo() == nil)
    }

    @Test func aNewChangeClearsRedo() throws {
        let (c, doc, _) = make()
        try c.perform(.setTempo(90))
        c.undo()
        #expect(c.canRedo)
        try c.perform(.setTempo(110))
        #expect(!c.canRedo)
        c.undo()
        #expect(doc.tempo == 100)
    }

    @Test func playbackAndNoOpsArentUndoable() throws {
        let (c, _, t) = make()
        try c.perform([.play, .setLoop(false)])
        try c.perform(.setTempo(100))                  // already 100
        #expect(throws: CommandError.self) { try c.perform(.setTempo(500)) }
        #expect(!c.canUndo)

        // A batch with both: undo brings back the tempo and leaves playback alone.
        try c.perform([.setTempo(80), .stop])
        #expect(c.undoTitle == "Undo Tempo 100 → 80 BPM")
        c.undo()
        #expect(!t.isPlaying && !t.loop)
    }

    @Test func undoAfterARefreshComesBackToTheSameTake() async throws {
        let (c, doc, _) = make()
        await doc.settle()
        let notes = doc.arrangement
        try c.perform(.refresh(.horns))
        try c.perform(.refresh(.horns))
        c.undo(); c.undo()
        await doc.settle()
        #expect(doc.arrangement == notes)
        #expect(doc.control(.horns).history.position == "1 / 1")
        c.redo()
        #expect(doc.control(.horns).history.position == "2 / 2")
    }

    @Test func menuTitles() throws {
        let (c, _, _) = make()
        #expect(c.undoTitle == nil && c.redoTitle == nil)
        try c.perform(.setDrumStyle(.sparse))
        #expect(c.undoTitle == "Undo Drum style: Sparse")
        try c.perform([.setSwing(0.1), .setKey("G")])
        #expect(c.undoTitle == "Undo 2 Changes")
        c.undo()
        #expect(c.redoTitle == "Redo 2 Changes")
    }

    @Test func undoReachesBackALimitedWay() throws {
        let (c, _, _) = make()
        for i in 0...Controller.undoLimit { try c.perform(.setTempo(60 + Double(i))) }
        #expect(c.undoStack.count == Controller.undoLimit)
        #expect(c.undoStack.first?.state.tempo == 60)
    }
}

/// The Edit menu's Undo and Redo, through a real undo manager.
@MainActor @Suite struct UndoManagerTests {
    @Test func theMenuStepsThroughBatches() throws {
        var next: UInt64 = 0
        let doc = GrooveDocument(seeds: { next += 1; return next })
        let c = Controller(doc: doc, transport: FakeTransport())
        let manager = UndoManager()
        manager.groupsByEvent = false
        c.undoManager = manager

        func send(_ commands: Command...) throws {
            manager.beginUndoGrouping()
            try c.perform(commands)
            manager.endUndoGrouping()
        }
        try send(.setTempo(90))
        try send(.setSwing(0.2), .setKey("G"))
        // Not undoable, so it registers nothing. (Sent outside a group: in the app the
        // manager opens a group only when something registers.)
        try c.perform([.play])
        #expect(manager.undoActionName == "2 Changes")

        manager.undo()
        #expect(doc.swing == 0 && doc.key == "" && doc.tempo == 90)
        #expect(manager.undoActionName == "Tempo 100 → 90 BPM")
        #expect(manager.redoActionName == "2 Changes")
        manager.undo()
        #expect(doc.tempo == 100 && !manager.canUndo)

        manager.redo()
        manager.redo()
        #expect(doc.tempo == 90 && doc.swing == 0.2 && !manager.canRedo)
        manager.undo()
        #expect(doc.swing == 0 && manager.canRedo)
    }

    @Test func sendKeepsTheRefusalForThePanel() {
        let c = Controller(doc: GrooveDocument(), transport: FakeTransport())
        #expect(c.send(.setTempo(300))?.reason == "Tempo must be from 40 to 240 BPM")
        #expect(c.refusal == "Tempo must be from 40 to 240 BPM")
        #expect(c.send(.setTempo(120)) == nil)
        #expect(c.refusal == nil)
    }

    @Test func panelKeys() {
        #expect(PanelKeys.command(for: " ", isPlaying: false, canPlay: true) == .play)
        #expect(PanelKeys.command(for: " ", isPlaying: true, canPlay: true) == .stop)
        #expect(PanelKeys.command(for: " ", isPlaying: false, canPlay: false) == nil)
        #expect(PanelKeys.command(for: "b", isPlaying: false, canPlay: true) == .refresh(.bass))
        #expect(PanelKeys.command(for: "H", isPlaying: false, canPlay: true) == .refresh(.horns))
        #expect(PanelKeys.command(for: "d", isPlaying: false, canPlay: true) == .refresh(.drums))
        #expect(PanelKeys.command(for: "x", isPlaying: false, canPlay: true) == nil)
        #expect(Part.allCases.map(PanelKeys.key) == ["b", "h", "d"])
    }
}
