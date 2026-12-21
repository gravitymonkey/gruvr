import Foundation
import GruvrCommands
import GruvrEngine
import Testing
@testable import GruvrUI

@MainActor @Suite struct LinkHandlerTests {
    /// A handler over the default document, with an undo manager set up as for a request
    /// from the socket: no click or key press has opened a group.
    private func make(undo: Bool = true) -> (LinkHandler, Controller, UndoManager?) {
        var next: UInt64 = 0
        let controller = Controller(doc: GrooveDocument(seeds: { next += 1; return next }), transport: FakeTransport())
        var manager: UndoManager?
        if undo {
            manager = UndoManager()
            manager!.groupsByEvent = false
            controller.undoManager = manager
        }
        return (LinkHandler(controller: controller, appVersion: "1.2"), controller, manager)
    }

    private func apply(_ h: LinkHandler, _ commands: Command...) async -> Link.Response {
        await h.handle(Link.Request(id: 1, method: .applyCommands, commands: commands))
    }

    @Test func hello() async {
        let (h, _, _) = make()
        #expect(await h.handle(Link.Request(id: 9, method: .hello))
                == Link.Response(id: 9, ok: true, linkVersion: Link.version, appVersion: "1.2"))
    }

    @Test func getStateReportsTheController() async {
        let (h, c, _) = make()
        let r = await h.handle(Link.Request(id: 2, method: .getState))
        #expect(r.ok && r.id == 2 && r.changes == [])
        #expect(r.state == c.stateReport)
    }

    @Test func applyCommandsChangesThingsAndReportsThem() async {
        let (h, c, _) = make()
        let r = await apply(h, .setTempo(92), .setDrumStyle(.halfTime))
        #expect(r.ok && r.error == nil)
        #expect(r.changes == ["Tempo 100 → 92 BPM", "Drum style: Half-time"])
        #expect(c.doc.tempo == 92 && r.state?.tempo == 92 && r.state?.parts["drums"]?.style == "half_time")
    }

    /// Parts regenerate in the background; an answer sent before they land would describe the
    /// old ones (found by hand: "Tight" drums right after a change to half-time).
    @Test func answersDescribeTheNewParts() async {
        let (h, c, _) = make()
        let before = await h.handle(Link.Request(id: 1, method: .getState)).state
        #expect(before?.parts["drums"]?.summary?.hasPrefix("Tight") == true)

        let applied = await apply(h, .setDrumStyle(.halfTime), .refresh(.horns)).state
        #expect(applied?.parts["drums"]?.summary?.hasPrefix("Half-time") == true)
        #expect(!c.doc.isGenerating && applied == c.stateReport)

        let undone = await h.handle(Link.Request(id: 2, method: .undo)).state
        #expect(undone?.parts == before?.parts)
        let redone = await h.handle(Link.Request(id: 3, method: .redo)).state
        #expect(redone?.parts == applied?.parts)
    }

    @Test func aWholeBatchIsOneUndo() async throws {
        let (h, c, manager) = make()
        let m = try #require(manager)
        _ = await apply(h, .setTempo(92), .setSwing(0.2), .refresh(.bass))
        #expect(m.undoActionName == "3 Changes")
        m.undo()
        #expect(c.doc.tempo == 100 && c.doc.swing == 0 && c.doc.control(.bass).history.seeds.count == 1)
        #expect(!m.canUndo)
    }

    @Test func aRefusedBatchChangesNothingAndLeavesNoUndo() async throws {
        let (h, c, manager) = make()
        let m = try #require(manager)
        let before = c.doc.state
        let r = await apply(h, .setTempo(92), .setSwing(2))
        #expect(!r.ok && r.changes == [])
        #expect(r.error == "Command 2 (set_swing): Swing must be from 0 to 0.5")
        #expect(c.doc.state == before && r.state?.tempo == 100)
        #expect(!m.canUndo)
    }

    /// An empty undo group on top would make the next ⌘Z do nothing.
    @Test func aBatchThatChangesNothingLeavesNoEmptyUndo() async throws {
        let (h, c, manager) = make()
        let m = try #require(manager)
        _ = await apply(h, .setTempo(92))
        _ = await apply(h, .play)
        _ = await apply(h, .setTempo(92))
        m.undo()
        #expect(c.doc.tempo == 100)
    }

    @Test func undoAndRedoShareTheMenusHistory() async throws {
        let (h, c, manager) = make()
        let m = try #require(manager)
        _ = await apply(h, .setTempo(92))
        _ = await apply(h, .setKey("G"))

        let undone = await h.handle(Link.Request(id: 4, method: .undo))
        #expect(undone.ok && undone.changes == ["Undo: Key: G"] && c.doc.key == "")
        m.undo()                                      // the Edit menu
        #expect(c.doc.tempo == 100)
        let redone = await h.handle(Link.Request(id: 5, method: .redo))
        #expect(redone.changes == ["Redo: Tempo 100 → 92 BPM"] && c.doc.tempo == 92)
        #expect(m.canRedo && m.redoActionName == "Key: G")
        #expect(redone.state?.lastChange == "Tempo 100 → 92 BPM")
    }

    @Test func nothingToUndoOrRedo() async {
        let (h, _, _) = make()
        #expect(await h.handle(Link.Request(id: 1, method: .undo)).error == "Nothing to undo")
        #expect(await h.handle(Link.Request(id: 1, method: .redo)).error == "Nothing to redo")
    }

    @Test func undoWorksWithoutAWindow() async {
        let (h, c, _) = make(undo: false)
        _ = await apply(h, .setTempo(92))
        #expect(await h.handle(Link.Request(id: 1, method: .undo)).ok && c.doc.tempo == 100)
    }

    @Test func changesEndTypingFirst() async {
        let (h, _, _) = make()
        var ended = 0
        h.endEditing = { ended += 1 }
        _ = await h.handle(Link.Request(id: 1, method: .getState))
        _ = await h.handle(Link.Request(id: 1, method: .hello))
        #expect(ended == 0)
        _ = await apply(h, .setTempo(92))
        _ = await h.handle(Link.Request(id: 1, method: .undo))
        _ = await h.handle(Link.Request(id: 1, method: .redo))
        #expect(ended == 3)
    }

    // MARK: Lines

    private func answer(_ h: LinkHandler, _ line: String) async throws -> Link.Response {
        let data = await h.handle(line: Data(line.utf8))
        #expect(data.last == UInt8(ascii: "\n"))
        return try JSONDecoder().decode(Link.Response.self, from: data)
    }

    @Test func aLineInALineOut() async throws {
        let (h, c, _) = make()
        let r = try await answer(h, #"{"id":12,"method":"apply_commands","commands":[{"type":"set_bars","bars":16}]}"#)
        #expect(r.id == 12 && r.ok && r.changes == ["Bars 8 → 16"] && c.doc.bars == 16)
    }

    @Test func unreadableLinesSayWhy() async throws {
        let (h, _, _) = make()
        let notJSON = try await answer(h, "hello?")
        #expect(notJSON.id == 0 && !notJSON.ok && notJSON.error?.hasPrefix("Couldn't read the request") == true)

        let unknownCommand = try await answer(h, #"{"id":3,"method":"apply_commands","commands":[{"type":"make_it_funky"}]}"#)
        #expect(unknownCommand.error?.contains("Unknown command “make_it_funky”") == true)
        #expect(unknownCommand.error?.contains("(at commands.[0].type)") == true)

        let missing = try await answer(h, #"{"id":3,"method":"apply_commands","commands":[{"type":"set_tempo"}]}"#)
        #expect(missing.error?.contains("missing \"bpm\"") == true)

        let unknownMethod = try await answer(h, #"{"id":3,"method":"dance"}"#)
        #expect(!unknownMethod.ok && unknownMethod.state == nil)

        let noCommands = try await answer(h, #"{"id":3,"method":"apply_commands"}"#)
        #expect(noCommands.id == 3 && noCommands.error == "apply_commands needs a non-empty \"commands\" list")
    }
}

@MainActor @Suite struct LinkNoticeTests {
    @Test func changesFromTheLinkShowOnThePanel() async {
        let c = Controller(doc: GrooveDocument(), transport: FakeTransport())
        let h = LinkHandler(controller: c, appVersion: "test")
        _ = await h.handle(Link.Request(id: 1, method: .getState))
        #expect(c.notice == nil)
        _ = await h.handle(Link.Request(id: 2, method: .applyCommands, commands: [.setTempo(92)]))
        #expect(c.notice?.text == "MCP · Tempo 100 → 92 BPM")
        let first = c.notice!.serial
        _ = await h.handle(Link.Request(id: 3, method: .applyCommands, commands: [.setTempo(500)]))
        #expect(c.notice?.text == "MCP refused · Tempo must be from 40 to 240 BPM")
        _ = await h.handle(Link.Request(id: 4, method: .undo))
        #expect(c.notice?.text == "MCP · Undo: Tempo 100 → 92 BPM")
        c.clearNotice(first)                       // an older notice's timer
        #expect(c.notice != nil)
        c.clearNotice(c.notice!.serial)
        #expect(c.notice == nil)
    }
}

@MainActor @Suite struct WindowUndoManagerTests {
    /// A window's undo manager groups by event. AI changes arrive with no event, and each
    /// must still be its own undo (found by hand: one ⌘Z took back two AI changes).
    @Test func eachAIChangeIsItsOwnUndo() async {
        let c = Controller(doc: GrooveDocument(), transport: FakeTransport())
        let m = UndoManager()
        #expect(m.groupsByEvent)
        c.undoManager = m
        let h = LinkHandler(controller: c, appVersion: "test")
        _ = await h.handle(Link.Request(id: 1, method: .applyCommands, commands: [.setSwing(0.2), .setDrumStyle(.halfTime)]))
        #expect(m.groupingLevel == 0)
        _ = await h.handle(Link.Request(id: 2, method: .applyCommands, commands: [.setTempo(96), .setBassStyle(.slap)]))
        #expect(m.groupingLevel == 0 && m.groupsByEvent)

        m.undo()
        #expect(c.doc.tempo == 100 && c.doc.bassStyle == nil)
        #expect(c.doc.swing == 0.2 && c.doc.drumStyle == .halfTime)
        m.undo()
        #expect(c.doc.swing == 0 && !m.canUndo)
        m.redo()
        m.redo()
        #expect(c.doc.tempo == 96 && c.doc.swing == 0.2)
    }
}
