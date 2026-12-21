// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GruvrApp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GruvrUI", targets: ["GruvrUI"]),
        .library(name: "GruvrCommands", targets: ["GruvrCommands"]),
    ],
    dependencies: [
        .package(path: "../GruvrEngine"),
    ],
    targets: [
        // What the app and the MCP helper share: commands, their schemas, the state report
        // and the limits. No UI, audio or main actor (docs/mcp.md, step 1).
        .target(name: "GruvrCommands", dependencies: [.product(name: "GruvrEngine", package: "GruvrEngine")]),
        .target(name: "GruvrUI", dependencies: ["GruvrCommands", .product(name: "GruvrEngine", package: "GruvrEngine")],
                resources: [.copy("Resources/logo.svg")]),
        .testTarget(name: "GruvrCommandsTests", dependencies: ["GruvrCommands", .product(name: "GruvrEngine", package: "GruvrEngine")]),
        .testTarget(name: "GruvrUITests", dependencies: ["GruvrUI", "GruvrCommands"]),
    ]
)
