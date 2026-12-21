import Darwin
import Foundation
import GruvrCommands

/// Why a tool call couldn't reach grüvr. The text goes to the AI as the tool's error.
public enum AppError: Error, Equatable, LocalizedError {
    /// No app is listening on the socket.
    case notOpen
    /// The app and this helper come from builds with different link messages.
    case mismatch(app: Int, helper: Int)
    /// The connection failed partway.
    case lost(String)

    public var errorDescription: String? {
        switch self {
        case .notOpen:
            "grüvr isn't open. Ask the user to open grüvr, then try again."
        case .mismatch(let app, let helper):
            "The open grüvr (link version \(app)) and this gruvr-mcp (link version \(helper)) come from different builds. Ask the user to rebuild grüvr and use the gruvr-mcp that comes with it."
        case .lost(let reason):
            "Lost the connection to grüvr: \(reason)"
        }
    }
}

/// Sends one request to the running grüvr and returns its answer.
public protocol AppConnection: Sendable {
    func send(_ method: Link.Method, commands: [Command]?) async throws(AppError) -> Link.Response
}

/// The real connection: the local socket the app listens on (docs/mcp.md, step 3). Each call
/// connects afresh and checks the link version first, so grüvr can be quit and reopened
/// between calls.
public struct SocketConnection: AppConnection {
    public let path: String

    public init(path: String = Link.socketPath) {
        self.path = path
    }

    public func send(_ method: Link.Method, commands: [Command]?) async throws(AppError) -> Link.Response {
        let path = self.path
        let result: Result<Link.Response, AppError> = await withCheckedContinuation { done in
            // The socket calls block, so they run off the async threads.
            DispatchQueue.global().async {
                done.resume(returning: Result { () throws(AppError) in try Self.exchange(path, method, commands) })
            }
        }
        return try result.get()
    }

    private static func exchange(_ path: String, _ method: Link.Method, _ commands: [Command]?) throws(AppError) -> Link.Response {
        let client: LinkClient
        do {
            client = try LinkClient(path: path)
        } catch .system("connect", let e) where e == ENOENT || e == ECONNREFUSED {
            throw .notOpen
        } catch {
            throw .lost(error.description)
        }
        do {
            let hello = try client.send(.hello)
            guard hello.linkVersion == Link.version else {
                throw AppError.mismatch(app: hello.linkVersion ?? 0, helper: Link.version)
            }
            return method == .hello ? hello : try client.send(method, commands: commands)
        } catch let error as AppError {
            throw error
        } catch let error as UnixSocketError {
            throw .lost(error.description)
        } catch {
            throw .lost(Link.describe(error))
        }
    }
}
