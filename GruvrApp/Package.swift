// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GruvrApp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GruvrUI", targets: ["GruvrUI"]),
    ],
    dependencies: [
        .package(path: "../GruvrEngine"),
    ],
    targets: [
        .target(name: "GruvrUI", dependencies: [.product(name: "GruvrEngine", package: "GruvrEngine")],
                resources: [.copy("Resources/logo.svg")]),
        .testTarget(name: "GruvrUITests", dependencies: ["GruvrUI"]),
    ]
)
