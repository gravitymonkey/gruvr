import Foundation
import GruvrCommands
import MCP

/// The MCP server that `gruvr-mcp` runs (docs/mcp.md): four tools, each passed to the
/// running grüvr through `app`.
public enum GruvrTools {
    public static let names = ["get_state", "apply_commands", "undo", "redo"]

    public static let instructions = """
        These tools drive grüvr, a Mac app that writes funk bass, horn and drum parts over \
        chords. They change the song that's open in the app, and the user hears it there. \
        Call get_state before changing anything. You can't hear the music: work from the \
        chords, the settings, each part's style and its summary line.
        """

    public static func makeServer(app: AppConnection, version: String = "1.0") async -> Server {
        let server = Server(info: Implementation(name: "gruvr", version: version, title: "grüvr"),
                            instructions: instructions)
        await register(on: server, app: app)
        return server
    }

    public static func register(on server: Server, app: AppConnection) async {
        await server.addTool(getState) { _, _ in
            await call(app, .getState)
        }
        await server.addTool(applyCommands) { arguments, _ in
            let commands: [Command]
            do {
                commands = try decodeCommands(arguments)
            } catch {
                return .error("Couldn't read the commands: \(Link.describe(error)). Nothing was changed.")
            }
            return await call(app, .applyCommands, commands: commands)
        }
        await server.addTool(undo) { _, _ in
            await call(app, .undo)
        }
        await server.addTool(redo) { _, _ in
            await call(app, .redo)
        }
    }

    // MARK: The tools

    static let getState = Tool(
        name: "get_state",
        description: """
            The song open in grüvr, as JSON: tempo (BPM), swing (0 to 0.5), key, variation \
            (0 to 1), bars, the chords (bars split by |) and any chord problems, whether it's \
            playing or looping, and for each part (bass, horns, drums) its style, which take \
            it's on out of how many, whether it's locked, muted or soloed, and a summary line \
            describing what it plays. Read it before changing anything.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        title: "Read the song",
        annotations: [.readOnly, .closedWorld])

    static let applyCommands = Tool(
        name: "apply_commands",
        description: """
            Changes the song open in grüvr. The commands run in order as one change: all are \
            checked first, and if any is refused nothing changes and the reason comes back as \
            an error, so fix the list and try again. One undo takes the whole change back. Bars \
            and beats count from 1. Returns a line per change, then the new state.

            Commands:
            \(Command.Kind.allCases.map { "- \($0.rawValue): \(CommandSchema.summary($0))" }.joined(separator: "\n"))
            """,
        inputSchema: value(CommandSchema.batch),
        title: "Change the song",
        annotations: [.nonDestructive, .closedWorld])

    static let undo = Tool(
        name: "undo",
        description: "Takes back the last change in grüvr, whether it came from the panel or from apply_commands, just like Edit ▸ Undo. Returns what was undone, then the new state.",
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        title: "Undo",
        annotations: [.nonDestructive, .closedWorld])

    static let redo = Tool(
        name: "redo",
        description: "Puts back the change that undo last took back. Returns what was redone, then the new state.",
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        title: "Redo",
        annotations: [.nonDestructive, .closedWorld])

    // MARK: Calls

    private struct Batch: Decodable {
        var commands: [Command]
    }

    static func decodeCommands(_ arguments: [String: Value]) throws -> [Command] {
        let json = try JSONEncoder().encode(Value.object(arguments))
        return try JSONDecoder().decode(Batch.self, from: json).commands
    }

    static func call(_ app: AppConnection, _ method: Link.Method, commands: [Command]? = nil) async -> CallTool.Result {
        let response: Link.Response
        do {
            response = try await app.send(method, commands: commands)
        } catch {
            return .error(error.errorDescription ?? "\(error)")
        }
        return result(response)
    }

    /// The answer as text for the AI: the change lines or the refusal, then the state.
    static func result(_ response: Link.Response) -> CallTool.Result {
        var parts: [String] = []
        if let error = response.error {
            parts.append(response.ok ? error : "\(error)\nNothing was changed.")
        }
        if !response.changes.isEmpty {
            parts.append(response.changes.joined(separator: "\n"))
        }
        if let state = response.state {
            parts.append((parts.isEmpty ? "" : "State now:\n") + stateText(state))
        }
        let text = parts.joined(separator: "\n\n")
        return response.ok ? .text(text) : .error(text)
    }

    static func stateText(_ state: StateReport) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(state)) ?? Data(), as: UTF8.self)
    }

    /// A schema from the command layer, as the SDK's JSON value.
    static func value(_ json: JSONValue) -> Value {
        // Both are plain JSON, so this can't fail for a schema the command layer builds.
        try! JSONDecoder().decode(Value.self, from: JSONEncoder().encode(json))
    }
}
