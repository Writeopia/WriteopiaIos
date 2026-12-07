// swift-tools-version: 6.2

import PackageDescription

let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

/// The text editor SDK, split like the Kotlin SDK:
/// - `Writeopia`: editing logic over the list of story steps (like the `writeopia` module).
/// - `WriteopiaUI`: state manager and the drawers of each step type (like `writeopia_ui`).
///
/// The editor screen and the free drawing are app features: `EditorFeature` and
/// `DrawingFeature` in the Features package.
let package = Package(
    name: "Editor",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v26)],
    products: [
        .library(name: "Writeopia", targets: ["Writeopia"]),
        .library(name: "WriteopiaUI", targets: ["WriteopiaUI"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(
            name: "Writeopia",
            dependencies: [.product(name: "WrModels", package: "Core")]
        ),
        .target(
            name: "WriteopiaUI",
            dependencies: [
                "Writeopia",
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "WriteopiaTests",
            dependencies: ["Writeopia", .product(name: "WrModels", package: "Core")]
        ),
        .testTarget(
            name: "WriteopiaUITests",
            dependencies: ["WriteopiaUI", "Writeopia", .product(name: "WrModels", package: "Core"), .product(name: "WrDesign", package: "Core")],
            swiftSettings: mainActorByDefault
        ),
    ]
)
