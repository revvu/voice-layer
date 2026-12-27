// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "voicebench",
    platforms: [.macOS("26.4")],
    targets: [
        .executableTarget(name: "voicebench", path: "Sources/voicebench")
    ],
    swiftLanguageModes: [.v5]
)
