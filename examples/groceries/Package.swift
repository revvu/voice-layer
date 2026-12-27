// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Groceries",
    platforms: [.macOS("26.0")],
    dependencies: [
        // In your own app, add the repository by its address instead (docs/voice-layer-apps.md, "Adding the Swift library").
        // The name is given because a path's own name is its folder's, which differs from one clone to the next.
        .package(name: "voice-layer", path: "../.."),
    ],
    targets: [
        // The list itself. The window and the tool both use it, so the tool can do whatever the window can.
        .target(name: "GroceryList"),
        // The command-line tool the model runs.
        .executableTarget(name: "grocery-list", dependencies: ["GroceryList"]),
        // The window, with Voice Layer's pill in it.
        .executableTarget(name: "Groceries", dependencies: [
            "GroceryList",
            .product(name: "VoiceLayerKit", package: "voice-layer"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
