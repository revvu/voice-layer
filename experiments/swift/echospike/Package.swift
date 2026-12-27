// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "echospike",
    platforms: [.macOS("26.0")],
    targets: [.executableTarget(name: "echospike", path: "Sources/echospike")],
    swiftLanguageModes: [.v5]
)
