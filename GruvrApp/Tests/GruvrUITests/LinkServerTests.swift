import Darwin
import Foundation
import GruvrCommands
import GruvrEngine
import Testing
@testable import GruvrUI

@MainActor @Suite(.serialized) struct LinkServerTests {
    /// A server over a fresh document, at a socket in a new temporary folder.
    private func make() -> (LinkServer, Controller, String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gl-\(UUID().uuidString.prefix(8))")
        let path = folder.appendingPathComponent("mcp.sock").path
        var next: UInt64 = 0
        let controller = Controller(doc: GrooveDocument(seeds: { next += 1; return next }), transport: FakeTransport())
        let handler = LinkHandler(controller: controller, appVersion: "test")
        return (LinkServer(path: path) { await handler.handle(line: $0) }, controller, path)
    }

    /// Runs a client's blocking calls off the main actor, which has to stay free to answer.
    private func withClient<T: Sendable>(_ path: String, _ body: @escaping @Sendable (LinkClient) throws -> T) async throws -> T {
        try await Task.detached { try body(try LinkClient(path: path)) }.value
    }

    @Test func requestsOverTheSocketReachTheController() async throws {
        let (server, c, path) = make()
        try server.start()
        defer { server.stop() }

        let (hello, applied) = try await withClient(path) { client in
            (try client.send(.hello), try client.send(.applyCommands, commands: [.setTempo(92), .refresh(.bass)]))
        }
        #expect(hello.ok && hello.linkVersion == Link.version && hello.appVersion == "test")
        #expect(applied.id == 2 && applied.ok)
        #expect(applied.changes == ["Tempo 100 → 92 BPM", "New bass take (2 / 2)"])
        #expect(c.doc.tempo == 92)
        #expect(c.notice?.text == "MCP · Tempo 100 → 92 BPM · New bass take (2 / 2)")
    }

    @Test func onlyThisUserCanReachTheSocket() throws {
        let (server, _, path) = make()
        try server.start()
        defer { server.stop() }
        let file = try FileManager.default.attributesOfItem(atPath: path)
        let folder = try FileManager.default.attributesOfItem(atPath: (path as NSString).deletingLastPathComponent)
        #expect((file[.posixPermissions] as? Int) == 0o600)
        #expect((folder[.posixPermissions] as? Int) == 0o700)
    }

    @Test func stoppingRemovesTheSocket() async throws {
        let (server, _, path) = make()
        try server.start()
        #expect(server.isRunning)
        server.stop()
        #expect(!server.isRunning && !FileManager.default.fileExists(atPath: path))
        await #expect(throws: UnixSocketError.system("connect", ENOENT)) {
            _ = try await withClient(path) { try $0.send(.hello) }
        }
    }

    @Test func aSocketLeftByACrashIsReplaced() async throws {
        let (server, _, path) = make()
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        close(try UnixSocket.listen(at: path))          // a socket file nobody answers
        #expect(FileManager.default.fileExists(atPath: path))
        try server.start()
        defer { server.stop() }
        #expect(try await withClient(path) { try $0.send(.hello) }.ok)
    }

    @Test func aSecondCopyDoesntTakeTheSocket() async throws {
        let (first, _, path) = make()
        try first.start()
        defer { first.stop() }
        let second = LinkServer(path: path) { $0 }
        #expect(throws: LinkServerError.alreadyRunning) { try second.start() }
        #expect(try await withClient(path) { try $0.send(.hello) }.appVersion == "test")
    }

    @Test func aBadLineIsAnsweredAndTheConnectionCarriesOn() async throws {
        let (server, c, path) = make()
        try server.start()
        defer { server.stop() }
        let (bad, good) = try await withClient(path) { client in
            (try client.send(line: "not json"), try client.send(.applyCommands, commands: [.setKey("G")]))
        }
        #expect(!bad.ok && bad.id == 0)
        #expect(good.ok && c.doc.key == "G")
    }

    @Test func clientsTakeTurns() async throws {
        let (server, c, path) = make()
        try server.start()
        defer { server.stop() }
        for bpm in [90.0, 95, 110] {
            let r = try await withClient(path) { try $0.send(.applyCommands, commands: [.setTempo(bpm)]) }
            #expect(r.state?.tempo == bpm)
        }
        #expect(c.doc.tempo == 110)
        #expect(c.undoStack.count == 3)
    }

    @Test func aClientWithNoAppSaysSo() {
        #expect(throws: UnixSocketError.system("connect", ENOENT)) {
            _ = try LinkClient(path: "/tmp/no-such-grüvr-\(UUID().uuidString.prefix(6)).sock")
        }
    }
}
