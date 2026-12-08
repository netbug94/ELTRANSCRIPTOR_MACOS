// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ElTranscriptor",
    platforms: [.macOS("26.4")],
    targets: [
        .target(name: "TranscriptorCore"),
        .executableTarget(name: "ElTranscriptor", dependencies: ["TranscriptorCore"]),
        .testTarget(name: "TranscriptorCoreTests", dependencies: ["TranscriptorCore"]),
    ]
)
