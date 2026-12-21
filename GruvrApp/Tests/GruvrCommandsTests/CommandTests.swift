import Foundation
import GruvrCommands
import GruvrEngine
import Testing

/// The JSON for every command. Anything that drives grüvr (an AI's tool calls, saved files)
/// relies on these exact shapes, so a change here is a breaking change.
let pinned: [(Command, String)] = [
    (.setProgression("Em7 | A7"), #"{"text":"Em7 | A7","type":"set_progression"}"#),
    (.setChord(bar: 2, beat: 3, chord: "D9"), #"{"bar":2,"beat":3,"chord":"D9","type":"set_chord"}"#),
    (.setBars(12), #"{"bars":12,"type":"set_bars"}"#),
    (.setTempo(92), #"{"bpm":92,"type":"set_tempo"}"#),
    (.setSwing(0.25), #"{"amount":0.25,"type":"set_swing"}"#),
    (.setKey("F MIN"), #"{"key":"F MIN","type":"set_key"}"#),
    (.setVariation(0.5), #"{"amount":0.5,"type":"set_variation"}"#),
    (.setBassStyle(.slap), #"{"style":"slap","type":"set_bass_style"}"#),
    (.setBassStyle(nil), #"{"style":"any","type":"set_bass_style"}"#),
    (.setHornStyle(.call), #"{"style":"call","type":"set_horn_style"}"#),
    (.setHornVoicing(.close9), #"{"type":"set_horn_voicing","voicing":"close9"}"#),
    (.setHornVoicing(nil), #"{"type":"set_horn_voicing","voicing":"any"}"#),
    (.setDrumStyle(.halfTime), #"{"style":"half_time","type":"set_drum_style"}"#),
    (.setDrumStyle(nil), #"{"style":"any","type":"set_drum_style"}"#),
    (.refresh(.horns), #"{"part":"horns","type":"refresh"}"#),
    (.refreshAll, #"{"type":"refresh_all"}"#),
    (.back(.bass), #"{"part":"bass","type":"back"}"#),
    (.forward(.drums), #"{"part":"drums","type":"forward"}"#),
    (.setLocked(.bass, true), #"{"on":true,"part":"bass","type":"set_locked"}"#),
    (.setMuted(.horns, false), #"{"on":false,"part":"horns","type":"set_muted"}"#),
    (.setSoloed(.drums, true), #"{"on":true,"part":"drums","type":"set_soloed"}"#),
    (.play, #"{"type":"play"}"#),
    (.stop, #"{"type":"stop"}"#),
    (.setLoop(false), #"{"on":false,"type":"set_loop"}"#),
]

@Suite struct CommandTests {
    private func encode(_ c: Command) throws -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try e.encode(c), as: UTF8.self)
    }

    private func decode(_ json: String) throws -> Command {
        try JSONDecoder().decode(Command.self, from: Data(json.utf8))
    }

    @Test func everyKindHasPinnedJSON() {
        let covered = Set(pinned.map(\.0.kind))
        #expect(covered == Set(Command.Kind.allCases), "missing: \(Set(Command.Kind.allCases).subtracting(covered))")
    }

    @Test(arguments: pinned.indices)
    func encodesToThePinnedJSON(_ i: Int) throws {
        #expect(try encode(pinned[i].0) == pinned[i].1)
    }

    @Test(arguments: pinned.indices)
    func decodesThePinnedJSON(_ i: Int) throws {
        #expect(try decode(pinned[i].1) == pinned[i].0)
    }

    @Test func aBatchRoundTrips() throws {
        let batch = pinned.map(\.0)
        let data = try JSONEncoder().encode(batch)
        #expect(try JSONDecoder().decode([Command].self, from: data) == batch)
    }

    @Test func keyOrderAndExtraFieldsDontMatter() throws {
        #expect(try decode(#"{"bpm": 96, "type": "set_tempo", "note": "ignored"}"#) == .setTempo(96))
    }

    @Test func unknownCommandsAreRejectedWithTheKnownNames() {
        #expect {
            try decode(#"{"type": "make_it_funkier"}"#)
        } throws: { error in
            "\(error)".contains("make_it_funkier") && "\(error)".contains("set_tempo")
        }
    }

    @Test func badValuesAreRejected() {
        #expect(throws: DecodingError.self) { try decode(#"{"type": "set_drum_style", "style": "polka"}"#) }
        #expect(throws: DecodingError.self) { try decode(#"{"type": "refresh", "part": "kazoo"}"#) }
        #expect {
            try decode(#"{"type": "set_horn_voicing", "voicing": "spread"}"#)
        } throws: { "\($0)".contains("Unknown voicing “spread”. Known: any, close, cluster, close9") }
        #expect(throws: DecodingError.self) { try decode(#"{"type": "set_tempo"}"#) }
    }
}
