// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrooveBuilder",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GrooveUI", targets: ["GrooveUI"]),
    ],
    dependencies: [
        .package(path: "../GrooveEngine"),
    ],
    targets: [
        .target(name: "GrooveUI", dependencies: [.product(name: "GrooveEngine", package: "GrooveEngine")],
                resources: [.copy("Resources/logo.svg")]),
        .testTarget(name: "GrooveUITests", dependencies: ["GrooveUI"]),
    ]
)
