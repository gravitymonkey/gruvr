import Foundation
import GruvrCommands

/// Answers the MCP helper's requests (docs/mcp.md, step 2) by calling the controller, the
/// same way the panel does. The socket server (step 3) feeds it lines and sends back what it
/// returns.
@MainActor
public final class LinkHandler {
    public let controller: Controller
    public let appVersion: String
    /// Ends any typing on the panel before a request changes things, so a half-typed chord
    /// is committed (or dropped) first and the window's undo history holds only whole
    /// changes. The app passes one; tests leave it empty.
    public var endEditing: () -> Void

    public init(controller: Controller, appVersion: String, endEditing: @escaping () -> Void = {}) {
        self.controller = controller
        self.appVersion = appVersion
        self.endEditing = endEditing
    }

    /// Reads one request line and returns the answer line. A line that isn't a request gets
    /// an answer with id 0 saying why.
    public func handle(line: Data) async -> Data {
        let response: Link.Response
        do {
            response = await handle(try JSONDecoder().decode(Link.Request.self, from: line))
        } catch {
            response = Link.Response(id: 0, ok: false, error: "Couldn't read the request: \(Link.describe(error))")
        }
        return (try? Link.line(response)) ?? Data("{\"id\":0,\"ok\":false,\"changes\":[]}\n".utf8)
    }

    /// Changes are made before this first suspends; only the answer waits, for the parts to
    /// be regenerated.
    public func handle(_ request: Link.Request) async -> Link.Response {
        switch request.method {
        case .hello:
            return Link.Response(id: request.id, ok: true, linkVersion: Link.version, appVersion: appVersion)

        case .getState:
            return await answer(request, ok: true)

        case .applyCommands:
            guard let commands = request.commands, !commands.isEmpty else {
                return await answer(request, ok: false, error: "apply_commands needs a non-empty \"commands\" list")
            }
            endEditing()
            // The controller registers the whole batch as one undo, in its own group.
            do {
                let outcome = try controller.perform(commands)
                if !outcome.changes.isEmpty { controller.announce("MCP · " + outcome.changes.joined(separator: " · ")) }
                return await answer(request, ok: true, changes: outcome.changes)
            } catch {
                controller.announce("MCP refused · " + error.reason)
                return await answer(request, ok: false, error: error.description)
            }

        case .undo, .redo:
            endEditing()
            let undoing = request.method == .undo
            let step = undoing ? controller.undoStack.last : controller.redoStack.last
            guard let step else {
                return await answer(request, ok: false, error: undoing ? "Nothing to undo" : "Nothing to redo")
            }
            // Through the window's undo manager when there is one, so the Edit menu and the
            // AI share one history.
            if let manager = controller.undoManager {
                undoing ? manager.undo() : manager.redo()
            } else {
                _ = undoing ? controller.undo() : controller.redo()
            }
            let verb = undoing ? "Undo" : "Redo"
            let changes = step.changes.map { "\(verb): \($0)" }
            controller.announce("MCP · " + changes.joined(separator: " · "))
            return await answer(request, ok: true, changes: changes)
        }
    }

    /// Parts regenerate in the background, so this waits for them: otherwise the state would
    /// pair the new styles and takes with the old parts' summary lines.
    private func answer(_ request: Link.Request, ok: Bool, changes: [String] = [], error: String? = nil) async -> Link.Response {
        await controller.doc.settle()
        return Link.Response(id: request.id, ok: ok, changes: changes, error: error, state: controller.stateReport)
    }
}
