// swift-tools-version: 6.2

import PackageDescription

let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Core",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v26)],
    products: [
        .library(name: "WrModels", targets: ["WrModels"]),
        .library(name: "WrUtils", targets: ["WrUtils"]),
        .library(name: "WrTutorials", targets: ["WrTutorials"]),
        .library(name: "WrStorage", targets: ["WrStorage"]),
        .library(name: "WrNetwork", targets: ["WrNetwork"]),
        .library(name: "WrPersistenceCore", targets: ["WrPersistenceCore"]),
        .library(name: "WrPersistence", targets: ["WrPersistence"]),
        .library(name: "WrAuthCore", targets: ["WrAuthCore"]),
        .library(name: "WrBilling", targets: ["WrBilling"]),
        .library(name: "WrAI", targets: ["WrAI"]),
        .library(name: "WrAITestSupport", targets: ["WrAITestSupport"]),
        .library(name: "WrLocalAI", targets: ["WrLocalAI"]),
        .library(name: "WrGenAI", targets: ["WrGenAI"]),
        .library(name: "WrPresentations", targets: ["WrPresentations"]),
        .library(name: "WrLocalPresentations", targets: ["WrLocalPresentations"]),
        .library(name: "WrHTTPServer", targets: ["WrHTTPServer"]),
        .library(name: "WrInterview", targets: ["WrInterview"]),
        .library(name: "WrDocuments", targets: ["WrDocuments"]),
        .library(name: "WrSession", targets: ["WrSession"]),
        .library(name: "WrTheme", targets: ["WrTheme"]),
        .library(name: "WrDesign", targets: ["WrDesign"]),
        .library(name: "WrNavigation", targets: ["WrNavigation"]),
        .library(name: "WrForceGraph", targets: ["WrForceGraph"]),
        .library(name: "WrSetupUI", targets: ["WrSetupUI"]),
    ],
    targets: [
        // MARK: Models and helpers

        .target(name: "WrModels"),
        // Pure helpers over the models, like `core/utils` of the Compose app. Not main-actor.
        .target(name: "WrUtils", dependencies: ["WrModels"]),

        // A force-directed layout of nodes and links, like `core/forcegraph` of the Compose app.
        .target(name: "WrForceGraph", swiftSettings: mainActorByDefault),

        // MARK: Infrastructure

        // Preferences, the private space folder and the session tokens, like
        // `core/configuration` of the Compose app. The tokens are here because WrNetwork
        // refreshes them.
        .target(name: "WrStorage", swiftSettings: mainActorByDefault),
        .target(name: "WrNetwork", dependencies: ["WrModels", "WrStorage"], swiftSettings: mainActorByDefault),
        // Repository and store protocols, like `writeopia_persistence_core` of the Compose app.
        // WrNetwork only for `APIError.notFound`, thrown by the default implementations.
        .target(name: "WrPersistenceCore", dependencies: ["WrModels", "WrNetwork"], swiftSettings: mainActorByDefault),
        // The tutorial notes and the easter eggs, like the `tutorials` module of the Compose app.
        .target(
            name: "WrTutorials",
            dependencies: ["WrModels", "WrPersistenceCore"],
            resources: [.copy("Resources/Tutorials")],
            swiftSettings: mainActorByDefault
        ),
        // The SQLite database of the documents, like `core/persistence_sqldelight` of the Compose
        // app: the private space, and the local cache of each workspace of the open space.
        .target(
            name: "WrPersistence",
            dependencies: ["WrModels", "WrNetwork", "WrPersistenceCore", "WrTutorials"],
            swiftSettings: mainActorByDefault
        ),

        // MARK: Domains

        // Sign in, accounts and team workspaces, like `core/auth_core` of the Compose app.
        .target(name: "WrAuthCore", dependencies: ["WrModels", "WrNetwork", "WrStorage"], swiftSettings: mainActorByDefault),
        // The subscription and the prices, like `core/billing` of the Compose app.
        .target(name: "WrBilling", dependencies: ["WrModels", "WrNetwork"], swiftSettings: mainActorByDefault),
        // The documents of a workspace on the backend and their sync with the local database and
        // with a folder of files, like `core/documents` of the Compose app.
        .target(
            name: "WrDocuments",
            dependencies: ["WrModels", "WrNetwork", "WrPersistenceCore", "WrPersistence"],
            swiftSettings: mainActorByDefault
        ),
        // The web presentations published from documents: generating, editing and the local
        // copies of their cards.
        // The question logic of the AI interviews (workspace and presentation assistants).
        .target(name: "WrInterview", swiftSettings: mainActorByDefault),
        .testTarget(name: "WrInterviewTests", dependencies: ["WrInterview"], swiftSettings: mainActorByDefault),
        .target(name: "WrPresentations", dependencies: ["WrModels", "WrNetwork", "WrPersistenceCore"], swiftSettings: mainActorByDefault),
        // Reading requests and writing answers for the small servers of the Mac app.
        .target(name: "WrHTTPServer", swiftSettings: mainActorByDefault),
        // Presentations made by a model on this Mac and shown in the browser. Resources/Slides is
        // a build of the WriteopiaSlides repository: see scripts/update-slides.sh.
        .target(
            name: "WrLocalPresentations",
            dependencies: ["WrAI", "WrHTTPServer", "WrInterview"],
            resources: [.copy("Resources/Slides")],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "WrLocalPresentationsTests",
            dependencies: ["WrLocalPresentations", "WrAI", "WrInterview", "WrLocalAI", "WrHTTPServer"],
            swiftSettings: mainActorByDefault
        ),
        // What every AI answers to (`AiStreaming`), the commands and providers, and the AI tasks
        // running in the background, like `core/ai` of the Compose app. The clients implement it
        // elsewhere: the cloud in WrGenAI, Apple Intelligence and Ollama in WrLocalAI.
        .target(name: "WrAI", dependencies: ["WrModels"], swiftSettings: mainActorByDefault),
        // Fakes of WrAI for the tests of the features; never linked into the app.
        .target(name: "WrAITestSupport", dependencies: ["WrAI", "WrModels"], swiftSettings: mainActorByDefault),
        // The AI of the backend: commands, writing agent, equations and header images, like
        // `core/genai` of the Compose app.
        .target(name: "WrGenAI", dependencies: ["WrAI", "WrModels", "WrNetwork"], swiftSettings: mainActorByDefault),
        // The AI on this device: Apple Intelligence, and Ollama / llmman with its configuration,
        // like `core/local_ai` of the Compose app.
        .target(name: "WrLocalAI", dependencies: ["WrAI", "WrModels", "WrNetwork"], swiftSettings: mainActorByDefault),

        // MARK: App state, UI and navigation

        // The phase of the app, the space, the user and the workspace, with the state tied to
        // them: the documents of the space and the AI that answers. The app's `AppContainer`
        // builds the services of the cloud for `onlineWorkspaceId`.
        .target(
            name: "WrSession",
            dependencies: [
                "WrModels", "WrNetwork", "WrStorage", "WrPersistenceCore", "WrPersistence",
                "WrAuthCore", "WrBilling", "WrDocuments", "WrAI", "WrGenAI", "WrLocalAI", "WrLocalPresentations",
            ],
            swiftSettings: mainActorByDefault
        ),
        // Colors, text styles and elevations of the design, and the color theme, like
        // `core/theme` of the Compose app.
        .target(name: "WrTheme", dependencies: ["WrModels"], swiftSettings: mainActorByDefault),
        // The shared components, like `core/common_ui` of the Compose app.
        .target(name: "WrDesign", dependencies: ["WrModels", "WrTheme"], swiftSettings: mainActorByDefault),
        // Routes and routers, like `core/navigation` of the Compose app but without the screens:
        // the app maps routes to the screens of the features.
        .target(name: "WrNavigation", dependencies: ["WrModels", "WrPersistenceCore"], swiftSettings: mainActorByDefault),
        // The setup pieces shared by the first-run setup and Settings: the AI provider, the local
        // AI configuration, the Apple Intelligence status and the private space folder, like
        // `core/local_ai_config` of the Compose app.
        .target(
            name: "WrSetupUI",
            dependencies: ["WrAI", "WrDesign", "WrLocalAI", "WrPersistence", "WrTheme"],
            swiftSettings: mainActorByDefault
        ),

        // MARK: Tests

        .testTarget(name: "WrUtilsTests", dependencies: ["WrUtils", "WrModels"]),
        .testTarget(name: "WrForceGraphTests", dependencies: ["WrForceGraph"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrNetworkTests", dependencies: ["WrNetwork", "WrModels", "WrStorage", "WrDocuments", "WrBilling", "WrAI", "WrGenAI"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrPersistenceTests", dependencies: ["WrPersistence", "WrPersistenceCore", "WrModels"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrDocumentsTests", dependencies: ["WrDocuments", "WrPersistence", "WrPersistenceCore", "WrModels", "WrNetwork", "WrStorage"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrPresentationsTests", dependencies: ["WrPresentations", "WrPersistenceCore", "WrModels", "WrNetwork", "WrStorage"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrAITests", dependencies: ["WrAI"], swiftSettings: mainActorByDefault),
        .testTarget(name: "WrLocalAITests", dependencies: ["WrLocalAI", "WrAI", "WrModels", "WrNetwork", "WrUtils"], swiftSettings: mainActorByDefault),
    ]
)
