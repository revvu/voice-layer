// swift-tools-version: 6.2
// The wake-fix bench's recognisers on whole clips: plain Parakeet (the app's), Parakeet with FluidAudio's custom
// vocabulary, and Apple's SpeechAnalyzer with and without the open apps' names as contextual strings.
// It uses the app's vendored FluidAudio (make -C app vendor), so it runs the same library version the app ships.
import PackageDescription

let package = Package(
    name: "wakefix",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "../../../app/vendor/FluidAudio")],
    targets: [
        .executableTarget(name: "wakefix", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
