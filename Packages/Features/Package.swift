// swift-tools-version: 6.2

import PackageDescription

let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let coreProducts: [Target.Dependency] = [
    .product(name: "WrModels", package: "Core"),
    .product(name: "WrNetwork", package: "Core"),
    .product(name: "WrPersistenceCore", package: "Core"),
    .product(name: "WrPersistence", package: "Core"),
    .product(name: "WrStorage", package: "Core"),
    .product(name: "WrAuthCore", package: "Core"),
    .product(name: "WrBilling", package: "Core"),
    .product(name: "WrAI", package: "Core"),
    .product(name: "WrLocalAI", package: "Core"),
    .product(name: "WrGenAI", package: "Core"),
    .product(name: "WrPresentations", package: "Core"),
    .product(name: "WrDocuments", package: "Core"),
    .product(name: "WrSession", package: "Core"),
    .product(name: "WrTheme", package: "Core"),
    .product(name: "WrDesign", package: "Core"),
    .product(name: "WrNavigation", package: "Core"),
    .product(name: "WrUtils", package: "Core"),
    .product(name: "WrTutorials", package: "Core"),
    .product(name: "WrSetupUI", package: "Core"),
]

let package = Package(
    name: "Features",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v26)],
    products: [
        .library(name: "AuthFeature", targets: ["AuthFeature"]),
        .library(name: "DrawingFeature", targets: ["DrawingFeature"]),
        .library(name: "WritingAgentFeature", targets: ["WritingAgentFeature"]),
        .library(name: "PresentationsFeature", targets: ["PresentationsFeature"]),
        .library(name: "EditorFeature", targets: ["EditorFeature"]),
        .library(name: "DocumentsGraphFeature", targets: ["DocumentsGraphFeature"]),
        .library(name: "DocumentsFeature", targets: ["DocumentsFeature"]),
        .library(name: "GlobalShellFeature", targets: ["GlobalShellFeature"]),
        .library(name: "SearchFeature", targets: ["SearchFeature"]),
        .library(name: "SettingsFeature", targets: ["SettingsFeature"]),
        .library(name: "ClaudeCodeFeature", targets: ["ClaudeCodeFeature"]),
        .library(name: "WorkspaceAssistantFeature", targets: ["WorkspaceAssistantFeature"]),
        .library(name: "PresentationAssistantFeature", targets: ["PresentationAssistantFeature"]),
        .library(name: "AssistantUI", targets: ["AssistantUI"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Editor"),
    ],
    targets: [
        // Free drawing, stored in `DRAWING` steps, like `features/drawing` of the Compose app.
        .target(
            name: "DrawingFeature",
            dependencies: [
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The suggestions of the writing agent while writing, like `features/writing_agent` of the
        // Compose app.
        .target(
            name: "WritingAgentFeature",
            dependencies: [
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrGenAI", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The side menu of the wide layouts and the folder tree of the iPad sidebar, like
        // `features/global_shell` of the Compose app. Shows the documents' folders and items.
        .target(
            name: "GlobalShellFeature",
            dependencies: [
                "DocumentsFeature",
                .product(name: "WrLocalPresentations", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The graph of the documents of a workspace around their folders or tags, like
        // `features/documents_graph` of the Compose app.
        .target(
            name: "DocumentsGraphFeature",
            dependencies: [
                .product(name: "WrForceGraph", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "DocumentsGraphFeatureTests",
            dependencies: [
                "DocumentsGraphFeature",
                .product(name: "WrForceGraph", package: "Core"),
                .product(name: "WrModels", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The web presentations of a document: making one from the editor, and editing the slides.
        .target(
            name: "PresentationsFeature",
            dependencies: [
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The editor screen of a document, like `features/editor` of the Compose app.
        .target(
            name: "EditorFeature",
            dependencies: [
                "DrawingFeature",
                "WritingAgentFeature",
                "PresentationsFeature",
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrGenAI", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "DrawingFeatureTests",
            dependencies: ["DrawingFeature"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "WritingAgentFeatureTests",
            dependencies: [
                "WritingAgentFeature",
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrAITestSupport", package: "Core"),
                .product(name: "WrGenAI", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "PresentationsFeatureTests",
            dependencies: [
                "PresentationsFeature",
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "EditorFeatureTests",
            dependencies: [
                "EditorFeature", "DrawingFeature",
                .product(name: "WrAITestSupport", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrGenAI", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrPersistence", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // The AI interview that proposes the folders and templates of a new workspace, like
        // `features/workspace_assistant` of the Compose app.
        // The views every AI interview screen is drawn with (`AssistantUi.kt` of the Compose app).
        .target(
            name: "AssistantUI",
            dependencies: [
                .product(name: "WrInterview", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // "+ → Presentation" of the documents menu: an AI interview about the presentation the
        // person wants, then the cloud AI makes it (`features/presentation_assistant` in Kotlin).
        .target(
            name: "PresentationAssistantFeature",
            dependencies: [
                "AssistantUI",
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrLocalPresentations", package: "Core"),
                .product(name: "WrInterview", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "PresentationAssistantFeatureTests",
            dependencies: [
                "PresentationAssistantFeature",
                .product(name: "WrInterview", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrLocalPresentations", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "WorkspaceAssistantFeature",
            dependencies: [
                "AssistantUI",
                .product(name: "WrInterview", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "WorkspaceAssistantFeatureTests",
            dependencies: [
                "WorkspaceAssistantFeature",
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "AuthFeature",
            dependencies: [
                "WorkspaceAssistantFeature",
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrAuthCore", package: "Core"),
                .product(name: "WrBilling", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrLocalAI", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
                .product(name: "WrSetupUI", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "DocumentsFeature",
            dependencies: [
                "EditorFeature",
                "PresentationsFeature",
                "PresentationAssistantFeature",
                .product(name: "WrInterview", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrStorage", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrLocalPresentations", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
                .product(name: "WrUtils", package: "Core"),
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
            ],
            swiftSettings: mainActorByDefault
        ),
        // Only what the search uses: the screen of a document comes from the app
        // (`SearchDependencies`), so neither the editor nor the session are needed.
        .target(
            name: "SearchFeature",
            dependencies: [
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrNavigation", package: "Core"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "ClaudeCodeFeature",
            dependencies: [
                .product(name: "WrHTTPServer", package: "Core"),
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrPresentations", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "SettingsFeature",
            dependencies: [
                .product(name: "WrModels", package: "Core"),
                .product(name: "WrNetwork", package: "Core"),
                .product(name: "WrPersistenceCore", package: "Core"),
                .product(name: "WrAuthCore", package: "Core"),
                .product(name: "WrBilling", package: "Core"),
                .product(name: "WrAI", package: "Core"),
                .product(name: "WrLocalAI", package: "Core"),
                .product(name: "WrGenAI", package: "Core"),
                .product(name: "WrDocuments", package: "Core"),
                .product(name: "WrDesign", package: "Core"),
                .product(name: "WrTheme", package: "Core"),
                .product(name: "WrTutorials", package: "Core"),
                .product(name: "WrSetupUI", package: "Core"),
                // The header pictures, drawn like in the editor.
                .product(name: "WriteopiaUI", package: "Editor"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "DocumentsFeatureTests",
            dependencies: ["DocumentsFeature", .product(name: "WrLocalPresentations", package: "Core")] + coreProducts,
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "SettingsFeatureTests",
            dependencies: ["SettingsFeature"] + coreProducts,
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "ClaudeCodeFeatureTests",
            dependencies: ["ClaudeCodeFeature"] + coreProducts + [
                .product(name: "WrHTTPServer", package: "Core"),
                .product(name: "Writeopia", package: "Editor"),
                .product(name: "WriteopiaUI", package: "Editor"),
            ],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "AuthFeatureTests",
            dependencies: ["AuthFeature", "WorkspaceAssistantFeature"] + coreProducts,
            swiftSettings: mainActorByDefault
        ),
    ]
)
