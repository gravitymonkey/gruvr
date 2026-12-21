import Foundation
import GruvrEngine
import Testing
@testable import GruvrUI

@MainActor @Suite struct DocumentStateTests {
    /// Seeds 1, 2, 3, ... so every run takes the same path.
    private func makeDoc() -> GrooveDocument {
        var next: UInt64 = 0
        return GrooveDocument(seeds: { next += 1; return next })
    }

    /// Changes nearly everything: takes, styles, settings, length, chords and switches.
    private func scramble(_ doc: GrooveDocument) {
        doc.refresh(.bass)
        doc.refresh(.bass)
        doc.back(.bass)
        doc.refresh(.drums)
        doc.bassStyle = .slap
        doc.drumStyle = .halfTime
        doc.hornStyle = .stabs
        doc.hornVoicing = .cluster
        doc.variation = 0.8
        doc.tempo = 87
        doc.swing = 0.3
        doc.key = "A MIN"
        doc.setProgression("Am7 | D9 | Am7 | E7")
        doc.setBars(12)
        doc.setLocked(.horns, true)
        doc.setMuted(.drums, true)
    }

    @Test func restoringGivesBackTheSameNotes() async throws {
        let doc = makeDoc()
        doc.refresh(.horns)
        doc.setSoloed(.bass, true)
        await doc.settle()
        let saved = doc.state
        let notes = try #require(doc.arrangement)

        scramble(doc)
        await doc.settle()
        #expect(doc.arrangement != notes)
        #expect(doc.state != saved)

        try doc.restore(saved)
        await doc.settle()
        #expect(doc.state == saved)
        #expect(doc.arrangement == notes)
        #expect(doc.bars == 8 && doc.progressionText == "Em7 | A7 | Em7 | A7 | Cmaj7 | B7 | Em7 | Em7 A7")
    }

    @Test func restoringAStateFromAnotherDocumentMatchesIt() async throws {
        let a = makeDoc()
        scramble(a)
        await a.settle()

        let b = makeDoc()
        try b.restore(a.state)
        await b.settle()
        #expect(b.state == a.state)
        #expect(b.arrangement == a.arrangement)
    }

    @Test func restoreRegeneratesOnce() async throws {
        let doc = makeDoc()
        scramble(doc)
        await doc.settle()
        let target = doc.state
        let other = makeDoc()
        await other.settle()

        let before = other.generationsStarted
        try other.restore(target)
        #expect(other.generationsStarted == before + 1)
    }

    @Test func survivesJSON() throws {
        let doc = makeDoc()
        scramble(doc)
        let data = try JSONEncoder().encode(doc.state)
        #expect(try JSONDecoder().decode(DocumentState.self, from: data) == doc.state)

        // Parts key the controls as an object, which reads well for people and AIs.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let controls = try #require(object["controls"] as? [String: Any])
        #expect(Set(controls.keys) == ["bass", "horns", "drums"])
        #expect(object["drumStyle"] as? String == "half_time")
    }

    /// States written before the horn voicing setting have no such field.
    @Test func aStateWithoutAVoicingReadsAsAny() throws {
        let doc = makeDoc()
        doc.hornVoicing = .close
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc.state)) as? [String: Any])
        #expect(object.removeValue(forKey: "hornVoicing") as? String == "close")
        let old = try JSONDecoder().decode(DocumentState.self, from: JSONSerialization.data(withJSONObject: object))
        try doc.restore(old)
        #expect(doc.hornVoicing == nil)
    }

    @Test func badStatesAreRefusedAndChangeNothing() async throws {
        let doc = makeDoc()
        await doc.settle()
        let before = doc.state
        var s = before

        s.bars = 5
        #expect(throws: DocumentStateError.bars(5)) { try doc.restore(s) }

        s = before
        s.cells.removeLast()
        #expect(throws: DocumentStateError.cellCount(expected: 32, got: 31)) { try doc.restore(s) }

        s = before
        s.controls[.horns] = nil
        #expect(throws: DocumentStateError.missingPart(.horns)) { try doc.restore(s) }

        // A hand-made history whose index points past its takes.
        let json = #"{"seeds":[5],"index":3}"#
        s = before
        s.controls[.drums]!.history = try JSONDecoder().decode(PartHistory.self, from: Data(json.utf8))
        #expect(throws: DocumentStateError.takeIndex(.drums)) { try doc.restore(s) }

        #expect(doc.state == before)
    }

    @Test func aStateWithBadChordsRestoresTheCellsButKeepsTheLastNotes() async throws {
        let doc = makeDoc()
        await doc.settle()
        let notes = doc.arrangement
        var s = doc.state
        s.cells[4] = "Hm7"
        try doc.restore(s)
        await doc.settle()
        #expect(doc.cell(4) == "Hm7")
        #expect(doc.cellErrors[4] != nil)
        #expect(doc.arrangement == notes)
    }
}
