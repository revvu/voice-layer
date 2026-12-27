// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "sttbench",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "vendor/argmax-oss-swift"),  // WhisperKit 1.1.1 with its CLI stripped: see vendor-patch-argmax.py
        // SwiftPM's download of FluidAudio's prebuilt NemoTextProcessing.xcframework hangs on this server, so
        // FluidAudio 0.18.4 is vendored with that one binary target pointed at a local copy; `make vendor` fetches both.
        .package(path: "vendor/FluidAudio"),
    ],
    targets: [
        .executableTarget(
            name: "sttbench",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Sources/sttbench"
        )
    ],
    swiftLanguageModes: [.v5]
)
