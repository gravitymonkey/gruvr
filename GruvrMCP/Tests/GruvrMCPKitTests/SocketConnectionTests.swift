import Darwin
import Foundation
import GruvrCommands
@testable import GruvrMCPKit
import Testing

/// A minimal app on a real socket: answers each request line with `answer`.
final class SocketApp: @unchecked Sendable {
    let path: String
    private let fd: Int32

    init(linkVersion: Int = Link.version, answer: @escaping @Sendable (Link.Request) -> Link.Response) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gm-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        path = folder.appendingPathComponent("s.sock").path
        fd = try UnixSocket.listen(at: path)
        let fd = self.fd
        Thread.detachNewThread {
            while case let client = accept(fd, nil, nil), client >= 0 {
                UnixSocket.noSigPipe(client)
                Thread.detachNewThread {
                    defer { close(client) }
                    var reader = LineReader(fd: client)
                    while let line = try? reader.next(), let request = try? JSONDecoder().decode(Link.Request.self, from: line) {
                        let response = request.method == .hello
                            ? Link.Response(id: request.id, ok: true, linkVersion: linkVersion, appVersion: "test")
                            : answer(request)
                        try? UnixSocket.writeAll(client, Link.line(response))
                    }
                }
            }
        }
    }

    func stop() {
        shutdown(fd, SHUT_RDWR)
        close(fd)
        unlink(path)
    }
}

@Suite struct SocketConnectionTests {
    @Test func aRequestGoesThroughTheSocket() async throws {
        let app = try SocketApp { request in
            Link.Response(id: request.id, ok: true, changes: request.commands?.map { "\($0)" } ?? [], state: sampleState)
        }
        defer { app.stop() }
        let r = try await SocketConnection(path: app.path).send(.applyCommands, commands: [.setTempo(92)])
        #expect(r.ok && r.changes.count == 1 && r.state == sampleState)
    }

    @Test func noSocketMeansNotOpen() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("gm-none.sock").path
        await #expect(throws: AppError.notOpen) {
            _ = try await SocketConnection(path: missing).send(.getState, commands: nil)
        }
    }

    /// grüvr crashed and left its socket file behind.
    @Test func aDeadSocketMeansNotOpen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gm-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("s.sock").path
        close(try UnixSocket.listen(at: path))
        await #expect(throws: AppError.notOpen) {
            _ = try await SocketConnection(path: path).send(.getState, commands: nil)
        }
    }

    @Test func aDifferentLinkVersionIsCaught() async throws {
        let app = try SocketApp(linkVersion: Link.version + 1) { Link.Response(id: $0.id, ok: true) }
        defer { app.stop() }
        await #expect(throws: AppError.mismatch(app: Link.version + 1, helper: Link.version)) {
            _ = try await SocketConnection(path: app.path).send(.getState, commands: nil)
        }
    }
}
