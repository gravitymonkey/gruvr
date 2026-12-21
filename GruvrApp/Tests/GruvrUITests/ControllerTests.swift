import Foundation
import GruvrCommands
import GruvrEngine
import Testing
@testable import GruvrUI

/// Playback without audio.
@MainActor final class FakeTransport: Transport {
    var isPlaying = false
    var loop = true
    func start() { isPlaying = true }
    func stop() { isPlaying = false }
}

@MainActor @Suite struct ControllerTests {
    /// A controller over the default 8-bar document, with seeds 1, 2, 3, ...
    private func make() -> (Controller, GrooveDocument, FakeTransport) {
        var next: UInt64 = 0
        let doc = GrooveDocument(seeds: { next += 1; return next })
        let transport = FakeTransport()
        return (Controller(doc: doc, transport: transport), doc, transport)
    }

    private func changes(_ c: Controller, _ commands: Command...) throws -> [String] {
        try c.perform(commands).changes
    }

    // MARK: One test per command

    @Test func setProgression() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setProgression("Am7 | D9 | Am7 | E7")) == ["Bars 8 → 4; Chords: Am7 | D9 | Am7 | E7"])
        #expect(doc.bars == 4 && doc.cell(4) == "D9")
        #expect(try changes(c, .setProgression("Am7 | D9 | Am7 | E7")) == [])
    }

    @Test func setChord() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setChord(bar: 2, beat: 3, chord: " D7 ")) == ["Bar 2 beat 3: D7"])
        #expect(doc.cell(6) == "D7")
        #expect(try changes(c, .setChord(bar: 2, beat: 3, chord: "")) == ["Bar 2 beat 3: cleared"])
        #expect(doc.cell(6) == "")
        #expect(try changes(c, .setChord(bar: 2, beat: 3, chord: "")) == [])
    }

    @Test func setBars() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setBars(16)) == ["Bars 8 → 16"])
        #expect(doc.bars == 16)
        #expect(try changes(c, .setBars(16)) == [])
    }

    @Test func songSettings() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setTempo(92), .setTempo(92.5)) == ["Tempo 100 → 92 BPM", "Tempo 92 → 92.5 BPM"])
        #expect(try changes(c, .setSwing(0.3)) == ["Swing 0% → 30%"])
        #expect(try changes(c, .setKey("A MIN"), .setKey("")) == ["Key: A MIN", "Key cleared"])
        #expect(try changes(c, .setVariation(0.8)) == ["Variation 20% → 80%"])
        #expect(doc.tempo == 92.5 && doc.swing == 0.3 && doc.key == "" && doc.variation == 0.8)
        #expect(try changes(c, .setTempo(92.5), .setSwing(0.3), .setVariation(0.8)) == [])
    }

    @Test func styles() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setBassStyle(.slap), .setHornStyle(.call), .setDrumStyle(.halfTime))
                == ["Bass style: Slap", "Horn style: Call-and-response", "Drum style: Half-time"])
        #expect(doc.bassStyle == .slap && doc.hornStyle == .call && doc.drumStyle == .halfTime)
        #expect(try changes(c, .setBassStyle(nil), .setDrumStyle(nil)) == ["Bass style: Any", "Drum style: Any"])
        #expect(try changes(c, .setHornStyle(.call)) == [])
    }

    @Test func hornVoicing() async throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setHornVoicing(.close9)) == ["Horn voicing: Close 9"])
        #expect(try changes(c, .setHornVoicing(.close9)) == [])
        for _ in 0..<5 {
            try c.perform(.refresh(.horns))
            await doc.settle()
            #expect(doc.arrangement?.horns.genes.voicing == .close9)
        }
        #expect(c.stateReport.parts["horns"]?.voicing == "close9" && c.stateReport.parts["bass"]?.voicing == nil)
        #expect(try changes(c, .setHornVoicing(nil)) == ["Horn voicing: Any"])
        #expect(c.stateReport.parts["horns"]?.voicing == "any")
        c.undo()
        #expect(doc.hornVoicing == .close9)
    }

    @Test func takes() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .refresh(.horns)) == ["New horns take (2 / 2)"])
        #expect(try changes(c, .back(.horns)) == ["Horns take 1 / 2"])
        #expect(try changes(c, .forward(.horns)) == ["Horns take 2 / 2"])
        #expect(doc.control(.horns).history.current == 4)
    }

    @Test func refreshAllSkipsLockedParts() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setLocked(.horns, true), .refreshAll)
                == ["Horns locked", "New takes: bass (2 / 2), drums (2 / 2)"])
        #expect(doc.control(.horns).history.seeds.count == 1)
        #expect(try changes(c, .setLocked(.bass, true), .setLocked(.drums, true), .refreshAll)
                == ["Bass locked", "Drums locked"])
    }

    @Test func mixer() throws {
        let (c, doc, _) = make()
        #expect(try changes(c, .setMuted(.drums, true), .setSoloed(.bass, true), .setLocked(.horns, true))
                == ["Drums muted", "Bass solo on", "Horns locked"])
        #expect(doc.control(.drums).muted && doc.control(.bass).soloed && doc.control(.horns).locked)
        #expect(try changes(c, .setMuted(.drums, false), .setSoloed(.bass, false), .setLocked(.horns, false))
                == ["Drums unmuted", "Bass solo off", "Horns unlocked"])
        #expect(try changes(c, .setMuted(.drums, false)) == [])
    }

    @Test func transport() throws {
        let (c, _, t) = make()
        #expect(try changes(c, .play, .play) == ["Playing"])
        #expect(t.isPlaying)
        #expect(try changes(c, .setLoop(false), .stop, .stop) == ["Loop off", "Stopped"])
        #expect(!t.isPlaying && !t.loop)
    }

    // MARK: Batches

    @Test func aBatchIsCheckedInOrder() throws {
        let (c, doc, _) = make()
        // Bar 12 exists once the batch has made it 12 bars long; "back" works after a refresh.
        _ = try c.perform([.setBars(12), .setChord(bar: 12, beat: 1, chord: "G7"), .refresh(.bass), .back(.bass)])
        #expect(doc.bars == 12 && doc.cell(44) == "G7")
        #expect(doc.control(.bass).history.position == "1 / 2")
    }

    @Test(arguments: [
        (Command.setTempo(39), "Tempo must be from 40 to 240 BPM"),
        (.setTempo(.nan), "Tempo must be from 40 to 240 BPM"),
        (.setSwing(0.6), "Swing must be from 0 to 0.5"),
        (.setVariation(-0.1), "Variation must be from 0 to 1"),
        (.setBars(10), "Bars must be one of 4, 8, 12, 16, 20, 24, 28, 32"),
        (.setChord(bar: 9, beat: 1, chord: "C"), "Bar 9 is outside 1–8"),
        (.setChord(bar: 1, beat: 5, chord: "C"), "Beat 5 is outside 1–4"),
        (.setChord(bar: 1, beat: 1, chord: ""), "Bar 1 beat 1 needs a chord"),
        (.back(.bass), "Bass has no earlier take"),
        (.forward(.drums), "Drums has no later take"),
    ])
    func outOfRangeValuesAreRefusedWithAReason(command: Command, reason: String) {
        let (c, _, _) = make()
        // Compared by index and reason, since NaN never equals itself.
        let error = #expect(throws: CommandError.self) { try c.perform([.setKey("X"), command]) }
        #expect(error?.index == 1)
        #expect(error?.reason == reason)
    }

    @Test func badChordsAreRefusedWithTheParsersReason() {
        let (c, _, _) = make()
        #expect(throws: CommandError.self) { try c.perform(.setChord(bar: 2, beat: 1, chord: "Hm7")) }
        #expect(throws: CommandError.self) { try c.perform(.setProgression("Em7 | A7")) }
        #expect(throws: CommandError.self) { try c.perform(.setProgression("Em7 | Hm7 | Em7 | A7")) }
    }

    @Test func aRefusedBatchChangesNothing() async throws {
        let (c, doc, t) = make()
        await doc.settle()
        let state = doc.state
        let generations = doc.generationsStarted

        let error = try #require(throws: CommandError.self) {
            try c.perform([.setTempo(80), .refresh(.bass), .play, .setLoop(false), .setSwing(2)])
        }
        #expect(error.index == 4)
        #expect(error.description == "Command 5 (set_swing): Swing must be from 0 to 0.5")
        #expect(doc.state == state)
        #expect(doc.generationsStarted == generations)
        #expect(!t.isPlaying && t.loop)
    }

    @Test func aBatchRegeneratesOnce() async throws {
        let (c, doc, _) = make()
        await doc.settle()
        let before = doc.generationsStarted
        _ = try c.perform([.setProgression("Am7 | D9 | Am7 | E7"), .setBars(12), .setDrumStyle(.halfTime),
                           .setBassStyle(.finger), .refresh(.horns), .setVariation(0.5)])
        #expect(doc.generationsStarted == before + 1)
        await doc.settle()
        #expect(doc.arrangement?.harmony.bars == 12)
    }

    @Test func settingsAndMixerOnlyDontRegenerate() async throws {
        let (c, doc, _) = make()
        await doc.settle()
        let before = doc.generationsStarted
        _ = try c.perform([.setTempo(90), .setSwing(0.2), .setKey("E MIN"), .setMuted(.bass, true), .play])
        #expect(doc.generationsStarted == before)
    }

    @Test func aBatchGivesTheSameNotesAsTheSameChangesOneByOne() async throws {
        let batch: [Command] = [.setBars(12), .refresh(.bass), .setHornStyle(.stabs), .refresh(.drums), .back(.drums)]
        let (a, docA, _) = make()
        _ = try a.perform(batch)
        let (b, docB, _) = make()
        for command in batch { _ = try b.perform(command) }
        await docA.settle()
        await docB.settle()
        #expect(docA.state == docB.state)
        #expect(docA.arrangement == docB.arrangement)
    }
}
