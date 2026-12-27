// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "appleturn",
    platforms: [.macOS("26.4")],
    targets: [
        .executableTarget(name: "appleturn", path: "Sources/appleturn")
    ],
    swiftLanguageModes: [.v5]
)
