// swift-tools-version: 6.2
import Foundation
import PackageDescription

// ONNX Runtime's library, fetched by `make vendor`: linked from vendor/ for builds and tests, and found in the app
// bundle's Frameworks folder once installed.
let ortLib = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("vendor/onnxruntime/lib").path

// The repository's top package, the library other apps add by address. The dependency below names it voice-layer because
// a path's own name is its folder's, which differs from one clone or worktree to the next.
let link: Target.Dependency = .product(name: "VoiceLink", package: "voice-layer")
let kit: Target.Dependency = .product(name: "VoiceLayerKit", package: "voice-layer")

// Build products one at a time (`swift build --product …`, as the Makefile does): swift-argument-parser's
// manual plugin fails to link against the Command Line Tools' PackagePlugin, and a whole-package build
// compiles every plugin in the graph, while a product build compiles only what the product needs.
let package = Package(
    name: "Voice",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(name: "voice-layer", path: ".."),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.6.1"),
        // FluidAudio 0.18.4 (Parakeet speech to text), vendored by `make vendor`: SwiftPM's download of its
        // prebuilt NemoTextProcessing.xcframework hangs here, so that binary target points at a local copy.
        .package(path: "vendor/FluidAudio"),
        // Runs the host app's command-line tool: an executable with an argument list, no shell.
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", exact: "1.0.2"),
        // The global hotkey: Carbon's RegisterEventHotKey behind a typed API, so no Accessibility permission.
        // KeyboardShortcuts 3.1.0 was tried first and does not build under the Command Line Tools: its recorder's
        // #Preview needs Xcode's PreviewsMacros plugin.
        .package(url: "https://github.com/soffes/HotKey.git", exact: "0.2.1"),
        // The official MCP Swift SDK: voice-tools serves Voice's one tool to Claude Code and Codex over stdin and stdout
        // with it. 1.0.0, not 0.12.x: Codex's client sends an object in its experimental capabilities, which 0.12.1
        // could not read, so it answered initialize with an error and Codex offered the model no tool.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0"),
        // AVFAudio raises an Objective-C exception on a broken precondition, which Swift cannot catch; this catches it
        // in Objective-C at the call and throws it as a Swift error (AudioEngine.avf).
        .package(url: "https://github.com/sindresorhus/ExceptionCatcher.git", exact: "2.2.1"),
        // voice-serve's HTTP server: Hummingbird 2 (Apache 2.0, on SwiftNIO, a release every few weeks), the light
        // choice of the three surveyed. Vapor 4 (MIT) is a whole web framework and its next major is still in beta;
        // SwiftNIO used directly (Apache 2.0) would mean writing HTTP request handling by hand; Apple's Network
        // framework has no HTTP server. Hummingbird builds by `swift build --product` with the Command Line Tools alone.
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.29.0"),
        // agent-link's Swift client (MIT, Foundation only).
        .package(url: "https://github.com/revvu/agent-link.git", from: "0.1.0"),
    ],
    targets: [
        .target(name: "VoiceCore", dependencies: [link, .product(name: "AgentLink", package: "agent-link"), .product(name: "Subprocess", package: "swift-subprocess")]),
        // ONNX Runtime 1.32.0's C API (MIT): runs Silero VAD and Smart Turn.
        .systemLibrary(name: "COnnxRuntime", path: "Sources/COnnxRuntime"),
        .target(name: "VoiceAudio", dependencies: [
            "VoiceCore", link, "COnnxRuntime",
            .product(name: "FluidAudio", package: "FluidAudio"),
            .product(name: "ExceptionCatcher", package: "ExceptionCatcher"),
        ], linkerSettings: [.unsafeFlags([
            "-L\(ortLib)",
            "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
            "-Xlinker", "-rpath", "-Xlinker", ortLib,
        ])]),
        .target(name: "VoiceUI", dependencies: ["VoiceCore", kit]),
        .executableTarget(name: "Voice", dependencies: [
            "VoiceCore", "VoiceAudio", "VoiceUI",
            .product(name: "HotKey", package: "HotKey"),
        ]),
        .executableTarget(name: "voice-check", dependencies: [
            "VoiceCore", "VoiceAudio", "VoiceUI", link, kit,
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        // An app's command for Voice: listen, say and status over the attach socket. Installed as `voice`; built as
        // voice-cli because a product named voice would share Voice.app's binary path on a case-insensitive disk.
        .executableTarget(name: "voice-cli", dependencies: [link]),
        // The tool server Claude Code starts beside itself: the app's one tool, by Voice's rules.
        .executableTarget(name: "voice-tools", dependencies: [
            "VoiceCore",
            .product(name: "MCP", package: "swift-sdk"),
        ]),
        // The headless Voice Layer: a turn as text over HTTP on loopback, its reply back one sentence at a time.
        .executableTarget(name: "voice-serve", dependencies: [
            "VoiceCore",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
            .product(name: "Hummingbird", package: "hummingbird"),
        ]),
        // What both test targets share: how long a test waits, and settings of its own.
        .target(name: "VoiceTestSupport", path: "Tests/VoiceTestSupport"),
        // Fixtures (recorded Claude Code streams and a fake claude) are read from the source folder.
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore", "VoiceUI", link, kit, "VoiceTestSupport"], exclude: ["Fixtures"]),
        // Fixtures: the turn models' Python reference numbers.
        .testTarget(name: "VoiceAudioTests", dependencies: [
            "VoiceCore", "VoiceAudio", "VoiceTestSupport", .product(name: "ExceptionCatcher", package: "ExceptionCatcher"),
        ], exclude: ["Fixtures"]),
    ],
    swiftLanguageModes: [.v5]
)
