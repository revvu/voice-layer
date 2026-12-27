// swift-tools-version: 6.0
// In-app runtime spike (b): llama.cpp's prebuilt XCFramework as a binary target, Command Line Tools only.
import PackageDescription

let package = Package(
    name: "inapp-llama",
    platforms: [.macOS("26.0")],
    targets: [
        // SwiftPM's own download of the release zip hung on this server (0% CPU, no progress, twice), so the
        // XCFramework is fetched first:  curl -fsSL -o vendor/llama.zip \
        //   https://github.com/ggml-org/llama.cpp/releases/download/b12818/llama-b12818-xcframework.zip
        //   && (cd vendor && unzip -q llama.zip && rm llama.zip)    (sha256 9ac9c8a4...5f82; vendor/ is gitignored)
        .binaryTarget(name: "llama", path: "vendor/build-apple/llama.xcframework"),
        .executableTarget(name: "inapp-llama", dependencies: ["llama"], path: "Sources/inapp-llama"),
    ],
    swiftLanguageModes: [.v5]
)
