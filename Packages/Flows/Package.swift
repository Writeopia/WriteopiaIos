// swift-tools-version: 6.2

import PackageDescription

let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

/// The layouts of the app, like `application/common_flows` of the Compose app: they put the
/// screens of the features together. The app gives them the screens; they never build one.
let package = Package(
    name: "Flows",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v26)],
    products: [
        .library(name: "WideScreenFlow", targets: ["WideScreenFlow"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Features"),
    ],
    targets: [
        // The window of the Mac: the tabs, each with its own navigation, saved per workspace.
        .target(
            name: "WideScreenFlow",
            dependencies: [
                .product(name: "GlobalShellFeature", package: "Features"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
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
