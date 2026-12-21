import Darwin
import Foundation

public enum UnixSocketError: Error, Equatable, CustomStringConvertible {
    case pathTooLong(String)
    /// A system call failed, with its errno.
    case system(String, Int32)
    /// The other end closed the connection.
    case closed
    case lineTooLong

    public var description: String {
        switch self {
        case .pathTooLong(let p): "The socket path is too long: \(p)"
        case .system(let call, let e): "\(call) failed: \(String(cString: strerror(e)))"
        case .closed: "The connection closed"
        case .lineTooLong: "A message was too long"
        }
    }
}

/// Local (Unix domain) stream sockets, for the link between the MCP helper and the app. A
/// socket is a file, so only processes that can open its folder can connect.
public enum UnixSocket {
    public static func connect(to path: String) throws(UnixSocketError) -> Int32 {
        var addr = try address(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        let result = withSockaddr(&addr) { Darwin.connect(fd, $0, $1) }
        guard result == 0 else {
            let e = errno
            close(fd)
            throw .system("connect", e)
        }
        noSigPipe(fd)
        return fd
    }

    /// Binds and listens at `path`, readable and writable by this user only. The caller
    /// removes any old file first.
    public static func listen(at path: String) throws(UnixSocketError) -> Int32 {
        var addr = try address(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system("socket", errno) }
        func fail(_ call: String) -> UnixSocketError {
            let e = errno
            close(fd)
            return .system(call, e)
        }
        guard withSockaddr(&addr, { bind(fd, $0, $1) }) == 0 else { throw fail("bind") }
        guard chmod(path, 0o600) == 0 else { throw fail("chmod") }
        guard Darwin.listen(fd, 8) == 0 else { throw fail("listen") }
        return fd
    }

    /// Writing to a closed connection returns an error instead of killing the process.
    public static func noSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func writeAll(_ fd: Int32, _ data: Data) throws(UnixSocketError) {
        var failure: UnixSocketError?
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = write(fd, base + offset, raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    failure = .system("write", errno)
                    return
                }
                offset += n
            }
        }
        if let failure { throw failure }
    }

    private static func address(_ path: String) throws(UnixSocketError) -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw .pathTooLong(path) }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    private static func withSockaddr<T>(_ addr: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

/// Reads newline-ended lines from a socket.
public struct LineReader {
    public let fd: Int32
    /// A line longer than this ends the connection.
    public var maxLine = 4 << 20
    private var buffer = Data()

    public init(fd: Int32) { self.fd = fd }

    /// The next line without its newline, or nil when the other end closes.
    public mutating func next() throws(UnixSocketError) -> Data? {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                return line
            }
            guard buffer.count <= maxLine else { throw .lineTooLong }
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                return nil
            } else if errno != EINTR {
                throw .system("read", errno)
            }
        }
    }
}

extension Link {
    /// Where the running app listens: `~/Library/Application Support/grüvr/mcp.sock`, or
    /// `$GRUVR_SOCKET` when set (for tests and development).
    public static var socketPath: String {
        if let path = ProcessInfo.processInfo.environment["GRUVR_SOCKET"], !path.isEmpty { return path }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("grüvr").appendingPathComponent("mcp.sock").path
    }
}

/// The helper's end of the link: sends a request and waits for its answer. Not thread-safe;
/// use one per task.
public final class LinkClient {
    private let fd: Int32
    private var reader: LineReader
    private var nextID = 1

    /// Fails with `connect` and ENOENT or ECONNREFUSED when grüvr isn't open.
    public init(path: String = Link.socketPath) throws(UnixSocketError) {
        fd = try UnixSocket.connect(to: path)
        reader = LineReader(fd: fd)
    }

    deinit { close(fd) }

    public func send(_ method: Link.Method, commands: [Command]? = nil) throws -> Link.Response {
        let id = nextID
        nextID += 1
        try UnixSocket.writeAll(fd, Link.line(Link.Request(id: id, method: method, commands: commands)))
        return try receive()
    }

    /// Sends a raw line, for tests of what the app does with bad input.
    public func send(line: String) throws -> Link.Response {
        try UnixSocket.writeAll(fd, Data((line + "\n").utf8))
        return try receive()
    }

    private func receive() throws -> Link.Response {
        guard let line = try reader.next() else { throw UnixSocketError.closed }
        return try JSONDecoder().decode(Link.Response.self, from: line)
    }
}
