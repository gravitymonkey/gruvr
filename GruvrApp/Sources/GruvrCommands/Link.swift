import Foundation

/// The messages between the MCP helper (`gruvr-mcp`) and the running app (docs/mcp.md).
/// One JSON object per line each way: the helper sends a request, the app answers it, in
/// order. For example:
///
///     → {"id":3,"method":"apply_commands","commands":[{"type":"set_tempo","bpm":92}]}
///     ← {"id":3,"ok":true,"changes":["Tempo 100 → 92 BPM"],"state":{...}}
public enum Link {
    /// Bumped when the messages change, so a helper and app from different builds notice.
    public static let version = 1

    public enum Method: String, Codable, Sendable, CaseIterable {
        /// Which app and link version is answering.
        case hello
        case getState = "get_state"
        case applyCommands = "apply_commands"
        case undo
        case redo
    }

    public struct Request: Codable, Equatable, Sendable {
        public var id: Int
        public var method: Method
        /// For `apply_commands`.
        public var commands: [Command]?

        public init(id: Int, method: Method, commands: [Command]? = nil) {
            self.id = id
            self.method = method
            self.commands = commands
        }
    }

    public struct Response: Codable, Equatable, Sendable {
        /// The request's id, or 0 if the request couldn't be read.
        public var id: Int
        public var ok: Bool
        /// One line per change, e.g. "Drum style: Half-time" or "Undo: Tempo 100 → 92 BPM".
        public var changes: [String]
        /// Why nothing changed: a refused command, or a request that couldn't be read.
        public var error: String?
        /// The state after the request (every answer but a failed read has it).
        public var state: StateReport?
        /// For `hello`.
        public var linkVersion: Int?
        public var appVersion: String?

        public init(id: Int, ok: Bool, changes: [String] = [], error: String? = nil, state: StateReport? = nil,
                    linkVersion: Int? = nil, appVersion: String? = nil) {
            self.id = id
            self.ok = ok
            self.changes = changes
            self.error = error
            self.state = state
            self.linkVersion = linkVersion
            self.appVersion = appVersion
        }
    }

    /// One message as a line of JSON, ending in a newline.
    public static func line<T: Encodable>(_ message: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(message) + Data("\n".utf8)
    }

    /// A decoding error in a sentence, e.g. "Unknown command “make_it_funky”. Known: ...".
    public static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.dataCorrupted(let c), DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c):
            return c.debugDescription + at(c.codingPath)
        case DecodingError.keyNotFound(let key, let c):
            return "missing \"\(key.stringValue)\"" + at(c.codingPath)
        default:
            return "\(error)"
        }
    }

    private static func at(_ path: [CodingKey]) -> String {
        path.isEmpty ? "" : " (at " + path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".") + ")"
    }
}
