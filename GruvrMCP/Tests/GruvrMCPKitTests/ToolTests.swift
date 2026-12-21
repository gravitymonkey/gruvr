import Foundation
import GruvrCommands
@testable import GruvrMCPKit
import MCP
import Synchronization
import Testing

/// A stand-in for the running app: records what it's sent and answers with `answer`.
final class FakeApp: AppConnection {
    let sent = Mutex<[Link.Request]>([])
    let answer: @Sendable (Link.Request) throws(AppError) -> Link.Response

    init(answer: @escaping @Sendable (Link.Request) throws(AppError) -> Link.Response = { request in
        Link.Response(id: request.id, ok: true, state: sampleState) }) {
        self.answer = answer
    }

    func send(_ method: Link.Method, commands: [Command]?) async throws(AppError) -> Link.Response {
        let request = Link.Request(id: 1, method: method, commands: commands)
        sent.withLock { $0.append(request) }
        return try answer(request)
    }
}

let sampleState = StateReport(
    tempo: 100, swing: 0, key: "E min", variation: 0.2, bars: 8, chords: "Em7 | A7",
    chordProblems: [],
    parts: ["bass": .init(style: "any", take: 1, takes: 1, locked: false, muted: false, soloed: false, summary: "busy")],
    playing: false, loop: true, lastChange: nil)

/// Starts the tools on one end of an in-memory MCP pair and connects a client to the other,
/// going through the real handshake.
func connect(_ app: AppConnection) async throws -> (Client, Server) {
    let server = await GruvrTools.makeServer(app: app)
    let (clientTransport, serverTransport) = InMemoryTransport.makePair()
    try await server.start(transport: serverTransport)
    let client = Client(name: "test", version: "1.0")
    try await client.connect(transport: clientTransport)
    return (client, server)
}

func text(_ result: CallTool.Result) -> String {
    result.content.compactMap { if case .text(let t, _, _) = $0 { t } else { nil } }.joined()
}

@Suite struct ToolTests {
    @Test func theFourToolsAreListed() async throws {
        let (client, server) = try await connect(FakeApp())
        defer { Task { await client.disconnect(); await server.stop() } }
        let tools = try await client.listTools().tools
        #expect(tools.map(\.name).sorted() == GruvrTools.names.sorted())

        let apply = try #require(tools.first { $0.name == "apply_commands" })
        #expect(apply.inputSchema == GruvrTools.value(CommandSchema.batch))
        #expect(apply.description?.contains("- set_tempo: Set the tempo.") == true)
        #expect(tools.first { $0.name == "get_state" }?.annotations.readOnlyHint == true)
        #expect(apply.annotations.readOnlyHint != true)
    }

    @Test func getStateReturnsTheStateAsJSON() async throws {
        let app = FakeApp()
        let (client, server) = try await connect(app)
        defer { Task { await client.disconnect(); await server.stop() } }
        let result = try await client.callTool(name: "get_state")
        #expect(!result.isError)
        let state = try JSONDecoder().decode(StateReport.self, from: Data(text(result).utf8))
        #expect(state == sampleState)
        #expect(app.sent.withLock { $0.map(\.method) } == [.getState])
    }

    @Test func applyCommandsSendsTypedCommandsAndReportsTheChanges() async throws {
        let app = FakeApp { request in
            Link.Response(id: request.id, ok: true, changes: ["Tempo 100 → 92 BPM", "Drum style: Half-time"], state: sampleState)
        }
        let (client, server) = try await connect(app)
        defer { Task { await client.disconnect(); await server.stop() } }
        let result = try await client.callTool(name: "apply_commands", arguments: [
            "commands": [["type": "set_tempo", "bpm": 92], ["type": "set_drum_style", "style": "half_time"]],
        ])
        #expect(!result.isError)
        #expect(text(result).hasPrefix("Tempo 100 → 92 BPM\nDrum style: Half-time\n\nState now:\n{"))
        #expect(app.sent.withLock { $0.first?.commands } == [.setTempo(92), .setDrumStyle(.halfTime)])
    }

    @Test func aRefusalIsAToolErrorTheAICanFix() async throws {
        let app = FakeApp { request in
            Link.Response(id: request.id, ok: false, error: "Command 1 (set_tempo): Tempo must be from 40 to 240 BPM", state: sampleState)
        }
        let (client, server) = try await connect(app)
        defer { Task { await client.disconnect(); await server.stop() } }
        let result = try await client.callTool(name: "apply_commands", arguments: ["commands": [["type": "set_tempo", "bpm": 300]]])
        #expect(result.isError)
        #expect(text(result).hasPrefix("Command 1 (set_tempo): Tempo must be from 40 to 240 BPM\nNothing was changed.\n\nState now:"))
    }

    @Test func commandsThatDontDecodeNeverReachTheApp() async throws {
        let app = FakeApp()
        let (client, server) = try await connect(app)
        defer { Task { await client.disconnect(); await server.stop() } }
        let unknown = try await client.callTool(name: "apply_commands", arguments: ["commands": [["type": "make_it_funky"]]])
        #expect(unknown.isError)
        #expect(text(unknown).contains("Unknown command “make_it_funky”"))
        #expect(text(unknown).hasSuffix("Nothing was changed."))
        let missing = try await client.callTool(name: "apply_commands", arguments: [:])
        #expect(missing.isError && text(missing).contains("missing \"commands\""))
        #expect(app.sent.withLock { $0.isEmpty })
    }

    @Test func whenGruvrIsntOpenTheToolsSaySo() async throws {
        let (client, server) = try await connect(FakeApp { _ throws(AppError) in throw .notOpen })
        defer { Task { await client.disconnect(); await server.stop() } }
        for name in GruvrTools.names {
            let result = try await client.callTool(name: name, arguments: name == "apply_commands" ? ["commands": [["type": "play"]]] : [:])
            #expect(result.isError)
            #expect(text(result) == "grüvr isn't open. Ask the user to open grüvr, then try again.")
        }
    }

    @Test func undoAndRedoPassThrough() async throws {
        let app = FakeApp { request in
            request.method == .undo
                ? Link.Response(id: request.id, ok: true, changes: ["Undo: Swing 0% → 20%"], state: sampleState)
                : Link.Response(id: request.id, ok: false, error: "Nothing to redo", state: sampleState)
        }
        let (client, server) = try await connect(app)
        defer { Task { await client.disconnect(); await server.stop() } }
        let undone = try await client.callTool(name: "undo")
        #expect(!undone.isError && text(undone).hasPrefix("Undo: Swing 0% → 20%\n\nState now:"))
        let redone = try await client.callTool(name: "redo")
        #expect(redone.isError && text(redone).hasPrefix("Nothing to redo"))
        #expect(app.sent.withLock { $0.map(\.method) } == [.undo, .redo])
    }
}
