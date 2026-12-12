// swift-tools-version: 6.2

import PackageDescription

let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

/// The layouts of the app, like `application/common_flows` of the Compose app: they put the
/// screens of the features together. The app gives them the screens; they never build one.
let package = Package(
    name: "Flows",
    defaultLocalization: "en",
    // iOS 18 like the app: the tabs of `CompactFlow` (`Tab`, the sidebar) need it.
    platforms: [.iOS(.v18), .macOS(.v26)],
    products: [
        .library(name: "WideScreenFlow", targets: ["WideScreenFlow"]),
        .library(name: "CompactFlow", targets: ["CompactFlow"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Editor"),
        .package(path: "../Features"),
    ],
    targets: [
        // The window of the Mac: the tabs, each with its own navigation, saved per workspace, the
        // side menu and the screens the app gives, and Claude Code working in the tab in front.
        .target(
            name: "WideScreenFlow",
            dependencies: [
                .product(name: "WriteopiaUI", package: "Editor"),
                .product(name: "ClaudeCodeFeature", package: "Features"),
                .product(name: "GlobalShellFeature", package: "Features"),
                .product(name: "SearchFeature", package: "Features"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The iPhone and the iPad: the tabs, which the iPad opens into a sidebar with the folder
        // tree, and the screens the app gives.
        .target(
            name: "CompactFlow",
            dependencies: [
                .product(name: "GlobalShellFeature", package: "Features"),
                .product(name: "SearchFeature", package: "Features"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "WideScreenFlowTests",
            dependencies: [
                "WideScreenFlow",
                .product(name: "WrNavigation", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
    ]
)
