// swift-tools-version: 6.2
import PackageDescription

// The library other apps add by this repository's address, which SwiftPM reads only from the top folder.
// It takes no outside package, so adding it downloads nothing else; Voice itself builds from app/Package.swift.
let package = Package(
    name: "VoiceLayer",
    platforms: [.macOS("26.0")],
    products: [
        // What an app embeds to attach to Voice: a client for a listen, the waveform view and the pill.
        .library(name: "VoiceLayerKit", targets: ["VoiceLayerKit"]),
        // The attach link's lines and socket alone, without a view.
        .library(name: "VoiceLink", targets: ["VoiceLink"]),
    ],
    targets: [
        .target(name: "VoiceLink"),
        .target(name: "VoiceLayerKit", dependencies: ["VoiceLink"]),
    ],
    swiftLanguageModes: [.v5]
)
