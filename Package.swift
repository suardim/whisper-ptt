// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "whisper-ptt",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PTTCore"),
        .testTarget(name: "PTTCoreTests", dependencies: ["PTTCore"], path: "tests/PTTCoreTests"),
    ]
)
