// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ELTRANSCRIPTOR-MACOS",
    platforms: [.macOS("26.4")],
    dependencies: [
        // Tells voices apart (SpeakerTracker.swift) and removes echo (EchoFreeMicrophone.swift). Pinned so
        // updates are deliberate.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: ["Diarizer"]),
    ],
    targets: [
        .target(name: "TranscriptorCore", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "ElTranscriptor", dependencies: ["TranscriptorCore"]),
        .testTarget(name: "TranscriptorCoreTests", dependencies: ["TranscriptorCore"]),
        .testTarget(name: "ElTranscriptorTests", dependencies: ["ElTranscriptor"]),
    ]
)
