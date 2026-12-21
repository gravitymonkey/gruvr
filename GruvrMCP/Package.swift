// swift-tools-version: 6.0
import PackageDescription

// The MCP helper (docs/mcp.md): Claude Code or Claude Desktop starts `gruvr-mcp`, speaks MCP
// to it over stdio, and it passes each tool call to the running grüvr over a local socket.
// A package of its own because the MCP SDK needs macOS 15 and the app targets 14.
let package = Package(
    name: "GruvrMCP",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "gruvr-mcp", targets: ["gruvr-mcp"]),
    ],
    dependencies: [
        .package(path: "../GruvrApp"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "1.0.0"),
    ],
    targets: [
        .target(name: "GruvrMCPKit", dependencies: [
            .product(name: "GruvrCommands", package: "GruvrApp"),
            .product(name: "MCP", package: "swift-sdk"),
        ]),
        .executableTarget(name: "gruvr-mcp", dependencies: ["GruvrMCPKit"]),
        .testTarget(name: "GruvrMCPKitTests", dependencies: ["GruvrMCPKit"]),
    ]
)
