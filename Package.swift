// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "CodexBar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "CodexBar", targets: ["CodexBar"]),
    ],
    targets: [
        .target(name: "CodexBarCore"),
        .executableTarget(
            name: "CodexBar",
            dependencies: ["CodexBarCore"]
        ),
        .testTarget(
            name: "CodexBarCoreTests",
            dependencies: ["CodexBarCore"]
        ),
        .testTarget(
            name: "CodexBarTests",
            dependencies: ["CodexBar"]
        ),
    ]
)
