// gruvr-mcp: an MCP server over stdio that drives the grüvr that's open on this Mac
// (docs/mcp.md). Claude Code, Claude Desktop or another MCP client starts it; it passes each
// tool call to the app over a local socket. It exits when standard input closes.
import Foundation
import GruvrMCPKit
import MCP

let server = await GruvrTools.makeServer(app: SocketConnection())
try await server.start(transport: StdioTransport())
do {
    try await server.waitUntilFinished()
} catch {
    FileHandle.standardError.write(Data("gruvr-mcp: \(error)\n".utf8))
    exit(1)
}
