// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "whisper-ptt",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", exact: "1.1.1"),
    ],
    targets: [
        .target(name: "PTTCore"),
        .executableTarget(
            name: "ptt-spike",
            dependencies: ["PTTCore", .product(name: "WhisperKit", package: "argmax-oss-swift")]
        ),
        .executableTarget(name: "mic-probe"),
        .testTarget(name: "PTTCoreTests", dependencies: ["PTTCore"], path: "tests/PTTCoreTests"),
    ]
)
