// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GruvrEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GruvrEngine", targets: ["GruvrEngine"]),
        .executable(name: "gruvr", targets: ["gruvr"]),
    ],
    targets: [
        .target(name: "GruvrEngine"),
        .executableTarget(name: "gruvr", dependencies: ["GruvrEngine"]),
        .testTarget(
            name: "GruvrEngineTests",
            dependencies: ["GruvrEngine"],
            resources: [.copy("Resources")]
        ),
    ]
)
