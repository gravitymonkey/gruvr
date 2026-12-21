import Darwin
import Foundation
import GruvrCommands

public enum LinkServerError: Error, Equatable, CustomStringConvertible {
    /// Another copy of grüvr is already listening.
    case alreadyRunning
    case socket(UnixSocketError)
    case folder(String)

    public var description: String {
        switch self {
        case .alreadyRunning: "Another copy of grüvr is already taking requests from the AI"
        case .socket(let e): e.description
        case .folder(let reason): "Couldn't make the socket's folder: \(reason)"
        }
    }
}

/// Listens on the local socket while grüvr is open (docs/mcp.md, step 3). Each line that
/// comes in is handed to `handle` on the main actor, like a click; the line it returns goes back
/// on the same connection, which reads its next line only after that.
public final class LinkServer: @unchecked Sendable {
    public let path: String
    private let handle: @MainActor @Sendable (Data) async -> Data
    private let lock = NSLock()
    private var source: DispatchSourceRead?

    public init(path: String = Link.socketPath, handle: @escaping @MainActor @Sendable (Data) async -> Data) {
        self.path = path
        self.handle = handle
    }

    deinit { stop() }

    public func start() throws(LinkServerError) {
        let folder = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw .folder(error.localizedDescription)
        }
        // A file left behind by a crash refuses connections and can go. One that answers
        // belongs to another copy of grüvr.
        if FileManager.default.fileExists(atPath: path) {
            if let fd = try? UnixSocket.connect(to: path) {
                close(fd)
                throw .alreadyRunning
            }
            unlink(path)
        }
        let fd: Int32
        do {
            fd = try UnixSocket.listen(at: path)
        } catch {
            throw .socket(error)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "grüvr link"))
        source.setEventHandler { [weak self] in
            while case let client = accept(fd, nil, nil), client >= 0 {
                // Each connection blocks on its own reads.
                _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                UnixSocket.noSigPipe(client)
                guard let self else { close(client); return }
                Thread.detachNewThread { self.serve(client) }
            }
        }
        source.setCancelHandler { close(fd) }
        lock.withLock { self.source = source }
        source.resume()
    }

    /// Stops listening and removes the socket file. Open connections finish when their
    /// other end closes.
    public func stop() {
        let source = lock.withLock {
            let s = self.source
            self.source = nil
            return s
        }
        guard let source else { return }
        source.cancel()
        unlink(path)
    }

    public var isRunning: Bool { lock.withLock { source != nil } }

    private func serve(_ fd: Int32) {
        defer { close(fd) }
        var reader = LineReader(fd: fd)
        while let line = try? reader.next() {
            guard line.contains(where: { !Set<UInt8>([32, 9, 13]).contains($0) }) else { continue }
            let answer = waitForAnswer(to: line)
            guard (try? UnixSocket.writeAll(fd, answer)) != nil else { return }
        }
    }

    /// Blocks this connection's own thread, never the main one, until `handle` answers.
    private func waitForAnswer(to line: Data) -> Data {
        final class Box: @unchecked Sendable { var answer = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let handle = self.handle
        Task { @MainActor in
            box.answer = await handle(line)
            done.signal()
        }
        done.wait()
        return box.answer
    }
}
