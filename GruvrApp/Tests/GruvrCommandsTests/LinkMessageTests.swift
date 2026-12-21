import Foundation
import GruvrCommands
import GruvrEngine
import Testing

/// The helper and the app may come from different builds, so the message shapes are pinned.
@Suite struct LinkMessageTests {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func methodNames() {
        #expect(Link.Method.allCases.map(\.rawValue) == ["hello", "get_state", "apply_commands", "undo", "redo"])
    }

    @Test func aRequestIsOneLine() throws {
        let line = try Link.line(Link.Request(id: 3, method: .applyCommands, commands: [.setTempo(92)]))
        #expect(text(line) == #"{"commands":[{"bpm":92,"type":"set_tempo"}],"id":3,"method":"apply_commands"}"# + "\n")
        #expect(text(try Link.line(Link.Request(id: 1, method: .hello))) == #"{"id":1,"method":"hello"}"# + "\n")
    }

    @Test func messagesRoundTrip() throws {
        let request = Link.Request(id: 7, method: .applyCommands, commands: [.refresh(.bass), .setDrumStyle(nil)])
        #expect(try JSONDecoder().decode(Link.Request.self, from: Link.line(request)) == request)

        let response = Link.Response(id: 7, ok: false, error: "Command 1 (set_tempo): Tempo must be from 40 to 240 BPM")
        #expect(text(try Link.line(response))
                == #"{"changes":[],"error":"Command 1 (set_tempo): Tempo must be from 40 to 240 BPM","id":7,"ok":false}"# + "\n")
        #expect(try JSONDecoder().decode(Link.Response.self, from: Link.line(response)) == response)
    }

    @Test func anUnknownStyleListsTheKnownOnes() {
        let line = Data(#"{"type":"set_drum_style","style":"four_on_floor"}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Command.self, from: line) }
        do {
            _ = try JSONDecoder().decode(Command.self, from: line)
        } catch {
            #expect(Link.describe(error) == "Unknown style “four_on_floor”. Known: any, "
                    + DrumStyle.allCases.map(\.rawValue).joined(separator: ", ") + " (at style)")
        }
    }
}
