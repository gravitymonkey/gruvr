// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrooveEngine",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GrooveEngine", targets: ["GrooveEngine"]),
        .executable(name: "groove", targets: ["groove"]),
    ],
    targets: [
        .target(name: "GrooveEngine"),
        .executableTarget(name: "groove", dependencies: ["GrooveEngine"]),
        .testTarget(
            name: "GrooveEngineTests",
            dependencies: ["GrooveEngine"],
            resources: [.copy("Resources")]
        ),
    ]
)
