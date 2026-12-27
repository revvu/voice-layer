// swift-tools-version: 6.0
// oswref: OpenSuperWhisper v0.15.5's own transcription code, unchanged, run headless over dictation/clips.json.
// Run ./setup.sh first: it fetches the checkout into vendor/ and builds the two binary targets its core needs.
import PackageDescription

let onnx = "vendor/OpenSuperWhisper/vendor/onnxruntime"
let package = Package(
    name: "oswref",
    platforms: [.macOS("14.0")],
    dependencies: [
        .package(path: "vendor/OpenSuperWhisper/OpenSuperWhisperCore"),
    ],
    targets: [
        .executableTarget(
            name: "oswref",
            dependencies: [.product(name: "OpenSuperWhisperCore", package: "OpenSuperWhisperCore")],
            path: "Sources/oswref",
            // The core's sherpa-onnx code references onnxruntime on Apple silicon; the app links it itself,
            // so a host outside the app does too (as the core's own test target does).
            linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/\(onnx)", "-lonnxruntime",
                                           "-Xlinker", "-rpath", "-Xlinker", "\(Context.packageDirectory)/\(onnx)"])]
        )
    ],
    swiftLanguageModes: [.v5]
)
