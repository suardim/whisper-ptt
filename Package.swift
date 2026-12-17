// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "whisper-ptt",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PTTCore"),
        .executableTarget(
            name: "WhisperPTT", dependencies: ["PTTCore"],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("AVFoundation"), .linkedFramework("CoreGraphics")]),
        .testTarget(name: "PTTCoreTests", dependencies: ["PTTCore"], path: "tests/PTTCoreTests"),
    ]
)
