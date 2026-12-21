# Modularization plan

How to split the native app into many small modules, using the `application/` folder of the Compose app (`Writeopia/application`) as the model. The Kotlin SDK (`writeopia`, `writeopia_ui`, `plugins/*`) and its Swift counterpart (`Writeopia`, `WriteopiaUI` in `Packages/Editor`) are out of scope: they stay as they are.

Progress is tracked in §7.

## 1. Where we are

The app already has three local Swift packages with 16 library targets:

| Package | Targets | Notes |
|---|---|---|
| `Core` | `WrModels`, `WrStorage`, `WrNetwork`, `WrData`, `WrSession`, `WrDesign` | `WrData` is a grab-bag of ~5,800 lines: auth, workspaces, documents, sync, SQLite, AI (cloud, Apple Intelligence, Ollama), presentations, media, equations, tutorials |
| `Editor` | `Writeopia`, `WriteopiaUI`, `Drawing`, `NoteEditor` | `Drawing` and `NoteEditor` are app features, not SDK |
| `Features` | `AuthFeature`, `SetupFeature`, `DocumentsFeature`, `SearchFeature`, `SettingsFeature`, `ClaudeCodeFeature` | `DocumentsFeature` also holds the side menu, the graph and presentations |
| App target `iosAppNat` | `RootView`, `MainTabView`, `MacMainView`, `MacTabs` (495 lines) | The tab model and the wide layout live in the app, where they can't be unit tested |

The main problems:

1. **`WrData` is one module for everything.** A change to `Sync.swift` rebuilds and retests AI, auth and presentations, and any feature that imports `WrData` can reach every API.
2. **`AppSession` (in `WrSession`, 620 lines) is a service locator.** It owns `APIClient`, `AuthAPI`, `WorkspacesAPI`, `AiAPI`, `OllamaAPI`, `AppleIntelligenceAi`, `LocalAiConfigController`, the documents repository, and builds `imageUploader`, `writingAgent`, `equations`, `headerImages`, `publishing`, `webPresentations`, `presentationCards` and `workspaceFolderSync` on demand. Every feature that takes the session depends on all of them.
3. **Features depend on features**: `SearchFeature` → `DocumentsFeature` (for `DocumentsRouter`), `SettingsFeature` → `ClaudeCodeFeature` and `SetupFeature`, `AuthFeature` → `SetupFeature`.
4. **Very large files**: `FolderContentsView.swift` (2,097), `WrComponents.swift` (1,565), `LocalDocumentsRepository.swift` (1,290), `Sync.swift` (1,268), `NoteEditorViewModel.swift` (1,191).

## 2. How the Compose app does it

```
application/
├── core/            models, utils, resources, theme, common_ui, connection, configuration,
│                    persistence_sqldelight / persistence_room / persistence_bridge,
│                    auth_core, billing, documents, genai, local_ai, local_ai_config, ai,
│                    forcegraph, navigation, notifications
├── features/        auth, account (= settings), editor, note_menu, global_shell, search,
│                    drawing, writing_agent, documents_graph, claude_code, notifications, update
├── common_flows/    wide_screen_common (puts the features together for desktop / tablet)
└── composeApp       entry points
```

The conventions to copy:

- **Layers.** `core` never depends on `features`; `features` depend on `core`; `common_flows` and the app put features together.
- **Each feature has `di/`, `navigation/`, `ui/`, `viewmodel/`, `data/`.** Dependencies come in through a per-feature `*Injector` (`AccountMenuKmpInjector`, …), not a global object.
- **Infrastructure is split by concern:** the network, configuration, persistence, auth, AI and documents each get their own module.

One thing **not** to copy: `core/navigation` depends on almost every feature. On iOS, the navigation module will hold only routes and router protocols; the app target maps routes to screens.

## 3. Target structure

Keep the `Wr` prefix for core modules and the `Feature` suffix for features. Swift *targets* are the modules; packages only group them by layer (see §6 for why).

```
Packages/
├── Core/                      (Compose: application/core)
│   ├── WrModels               core/models          (existing, receives AI enums)
│   ├── WrUtils                core/utils           (small pure helpers, Markdown ⇄ steps)
│   ├── WrTutorials            :tutorials           (tutorial notes, easter eggs)
│   ├── WrConfiguration        core/configuration   (today's WrStorage: Preferences, PrivateSpaceFolder)
│   ├── WrNetwork              core/connection      (existing: APIClient, APIConfig, APIError)
│   ├── WrPersistenceCore      plugins/persistence_core (store protocols only)
│   ├── WrPersistence          core/persistence_sqldelight (SQLite, local repository)
│   ├── WrAuthCore             core/auth_core       (AuthAPI, WorkspacesAPI; TokenStore stays in WrConfiguration, see §3.1)
│   ├── WrBilling              core/billing         (subscription, prices, checkout)
│   ├── WrDocuments            core/documents       (remote repository, sync, folder sync, media)
│   ├── WrPresentations        (no Compose module; split from WrData)
│   ├── WrGenAI                core/genai           (cloud AI: AiAPI, writing agent, equations, header images)
│   ├── WrLocalAI              core/local_ai        (Ollama, Apple Intelligence, auto-config)
│   ├── WrAI                   core/ai              (provider choice, AiTasks, prompts)
│   ├── WrSession              (slimmed AppSession: phase, space, user, workspace)
│   ├── WrTheme                core/theme           (WrTheme, ColorHex, ColorScheme+Theme)
│   ├── WrDesign               core/common_ui       (components, swipe selection, layouts)
│   ├── WrLocalAiConfigUI      core/local_ai_config (LocalAiConfigView, AiSetupContent)
│   ├── WrNavigation           core/navigation      (routes and router protocols only)
│   └── WrForceGraph           core/forcegraph      (graph simulation, no UI)
├── Editor/                    SDK — out of scope; keeps only Writeopia + WriteopiaUI
├── Features/                  (Compose: application/features)
│   ├── AuthFeature            features/auth
│   ├── SetupFeature           (Mac first-run setup: AI + private space folder)
│   ├── PaywallFeature         (from AuthFeature; Compose keeps it under auth + billing)
│   ├── EditorFeature          features/editor      (today's NoteEditor)
│   ├── DrawingFeature         features/drawing     (today's Drawing)
│   ├── WritingAgentFeature    features/writing_agent
│   ├── DocumentsFeature       features/note_menu   (folder grid, selection, folder edit)
│   ├── DocumentsGraphFeature  features/documents_graph
│   ├── PresentationsFeature   (presentation sheet + edit screen)
│   ├── GlobalShellFeature     features/global_shell (SideGlobalMenu, AiTasksIndicator)
│   ├── SearchFeature          features/search
│   ├── SettingsFeature        features/account
│   └── ClaudeCodeFeature      features/claude_code
├── Flows/                     (Compose: application/common_flows)
│   ├── WideScreenFlow         wide_screen_common   (MacMainView, MacTabs, landscape layout)
│   └── CompactFlow            (iPhone tabs: MainTabView)
└── iosAppNat (app target)     composeApp: entry point, RootView, composition root
```

### 3.1 What moves where

**`WrData` is removed.** Its files are split:

| File(s) in `WrData` | New module |
|---|---|
| `AuthAPI.swift`, `WorkspacesAPI.swift` | `WrAuthCore`. `TokenStore` stays in `WrStorage`/`WrConfiguration`: `WrNetwork`'s `APIClient` refreshes the tokens, so moving it up would make a cycle |
| subscription / billing calls from `AuthAPI` and `AppSession` (`subscription()`, premium tier) | `WrBilling` |
| `DocumentsRepository.swift` (protocol + `MoveError`, `SearchResults`, extension) | protocol → `WrPersistenceCore`; `RemoteDocumentsRepository` → `WrDocuments` |
| `StepStore`, `WebPresentationStoring`, `WorkspaceFolderStore` protocols | `WrPersistenceCore` |
| `SQLiteDatabase.swift`, `ComposeDatabase.swift`, `LocalDocumentsRepository.swift` | `WrPersistence` |
| `Sync.swift` | `WrDocuments`, split into `SyncAPI.swift`, `DocumentStepSync.swift`, `ConflictHandlers.swift`, `SyncedDocumentsRepository.swift` |
| `WorkspaceFolderSync.swift`, `MediaAPI.swift`, `PublishingAPI.swift`, `ContentLoadActivity.swift` | `WrDocuments` |
| `WebPresentationsAPI.swift`, `WebPresentationsRepository.swift` | `WrPresentations` |
| `AiAPI.swift` (`AiAPI`, `AiStreamError`), `WritingAgentAPI.swift`, `EquationAPI.swift`, `HeaderImagesAPI.swift` | `WrGenAI` |
| `AiAPI.swift` (`AiStreaming` protocol), `AiCommand`, `AiProvider`, `AiCommandPrompts`, `AiStreamError` | `WrAI`, so `WrLocalAI` and `WrGenAI` can both implement `AiStreaming` (see §4). The enums stay with the protocol rather than going to `WrModels`; `AiCommand.path` (a backend route) became a private extension next to `AiAPI` |
| `OllamaAPI.swift`, `OllamaAi.swift`, `AppleIntelligenceAi.swift`, `LocalAiAutoConfigAPI.swift` | `WrLocalAI` |
| `AiTasks.swift`, `AiPrompts.swift` | `WrAI` |
| `MarkdownToDocument.swift` | `WrUtils` |
| `Resources/Tutorials`, the tutorial loader of `LocalDocumentsRepository`, `EasterEggs.swift` | `WrTutorials` (the Compose app has a `:tutorials` module; there are no shared strings or assets yet for a `WrResources`) |

**`WrSession`**
- `LocalAiConfigController` → `WrLocalAI`.
- `resolvedAi` / `aiClient` (choosing Apple Intelligence, local or cloud) → an `AiResolver` in `WrAI`.
- The lazily-built services (`imageUploader`, `writingAgent`, `equations`, `headerImages`, `publishing`, `webPresentations`, `presentationCards`, `workspaceFolderSync`, `documents`) → the composition root in the app target (§5).
- What stays: `phase`, `spaceType`, `user`, `workspace`, the private-space and workspace folders, `documentsVersion`, the phase transitions (sign in/out, switch space, offline setup steps). This is the counterpart of Compose's auth state + configuration.

**`WrDesign`** → `WrTheme` (`WrTheme.swift`, `ColorHex.swift`, `ColorScheme+Theme.swift`) + `WrDesign` (everything else). Split `WrComponents.swift` into one file per component group (buttons, fields, cards, menus, sheets).

**`Editor` package** → keeps `Writeopia` and `WriteopiaUI` only. `Drawing` → `Features/DrawingFeature`; `NoteEditor` → `Features/EditorFeature`, with:
- `WritingAgent/*` and `WritingAgentStateManagerExtensions` consumers → `WritingAgentFeature` (the extensions themselves stay in `WriteopiaUI` if they only touch the state manager).
- `PresentationsSheet`, `PresentationsViewModel` → `PresentationsFeature`.
- `NoteEditorViewModel.swift` split by concern (AI commands, export, links, tags, images) into extensions in separate files.

**`DocumentsFeature`**
- `DocumentsRouter`, `DocumentsRoute` and the tab "place" → `WrNavigation` (removes `SearchFeature` → `DocumentsFeature`).
- `SideGlobalMenu`, `AiTasksIndicator` → `GlobalShellFeature`.
- `DocumentsGraphView` → `DocumentsGraphFeature`; the layout and simulation part of `DocumentsGraphModel` → `WrForceGraph`.
- `PresentationEditView`, `PresentationEditViewModel`, `FolderPresentations`, `FolderMenuPresentations` → `PresentationsFeature`.
- `FolderContentsView.swift` (2,097 lines) split into `FolderContentsView`, `FolderContentsViewModel`, the grid/list cells, the drag-and-drop handling and the toolbars.

**`SetupFeature` / `AuthFeature`**
- `LocalAiConfigView`, `AiSetupContent`, `AppleIntelligenceStatusView` → `WrLocalAiConfigUI` (core UI, like Compose's `local_ai_config`), so Settings and Setup both use it without depending on each other.
- `PrivateSpaceFolderPicker` stays in `SetupFeature`; `LocalAiSetupView`, `LocalFolderSetupView` move from `AuthFeature` to `SetupFeature`.
- `PaywallView` → `PaywallFeature` (depends on `WrBilling`).

**`SettingsFeature`**: the Claude Code section is passed in as a view by the app (`settingsSections:`), instead of `SettingsFeature` importing `ClaudeCodeFeature`.

**App target**: `MacMainView`, `MacTabs` → `WideScreenFlow`; `MainTabView` → `CompactFlow`. The app keeps `WriteopiaNativeApp`, `RootView` and the composition root.

## 4. Dependency rules

```
App ─► Flows ─► Features ─► Core ─► (Editor SDK)
```

1. `Core` targets never import a `Feature` or `Flow`.
2. A `Feature` imports only `Core` targets and the SDK, except for these allowed edges (same as Compose):
   - `EditorFeature` → `DrawingFeature`, `WritingAgentFeature`, `PresentationsFeature`
   - `DocumentsFeature` → `PresentationsFeature`, `PresentationAssistantFeature` ("+" → Presentation opens the assistant, like Compose's `note_menu` → `presentation_assistant`)
   - `WorkspaceAssistantFeature`, `PresentationAssistantFeature` → `AssistantUI` (the screens both AI interviews share, Compose's `core/ai_interview`)
   - `GlobalShellFeature` → none (receives what it shows through `WrNavigation`)
   - `AuthFeature` → `WorkspaceAssistantFeature` ("New workspace" opens the assistant, like Compose's `auth` → `workspace_assistant`)
3. Features navigate through `WrNavigation` routes; only `Flows` and the app map routes to screens.
4. Features don't take `AppSession`. Each feature exposes a small `Dependencies` struct (Compose's `*Injector`) listing the protocols it needs; the app fills it.
5. Within `Core`, the layering is:
   ```
   WrModels, WrUtils
     └► WrConfiguration, WrNetwork, WrPersistenceCore, WrTheme
          └► WrTutorials, WrAuthCore, WrBilling, WrDesign, WrNavigation, WrForceGraph
               └► WrPersistence (uses WrTutorials to seed a new space)
                    └► WrDocuments, WrPresentations, WrAI
                         └► WrGenAI, WrLocalAI (implement WrAI.AiStreaming)
                              └► WrLocalAiConfigUI, WrSession
   ```
   `AiStreaming` lives in `WrAI` so that both AI implementations depend on it and `WrAI` doesn't depend on them; `AiResolver` takes the clients by protocol.

`.github/scripts/check_module_deps.py` checks these rules: it reads each `Package.swift` with `swift package dump-package` and fails on a forbidden edge, on a non-test target using a `*TestSupport` target, and on a source file importing a Writeopia module its target doesn't declare. The allowed feature-to-feature edges are listed in the script. CI runs it first in the macOS job; `--report` prints without failing.

## 5. Dependency injection

Same idea as the Compose `*Injector` classes, without a framework. Tried first on Search (step 2):

```swift
// Features/Sources/SearchFeature/SearchView.swift
public struct SearchDependencies<DocumentScreen: View> {
    public let documents: DocumentsRepository                          // WrPersistenceCore
    public let documentScreen: (DocumentDestination) -> DocumentScreen // built by the app
}
```

```swift
// iosAppNat/AppContainer.swift — the composition root
@MainActor
struct AppContainer {
    let session: AppSession
    func search() -> SearchDependencies<NoteEditorView> { … }
    func searchScreen() -> some View { … }                 // with the reset identity
    func documentScreen(_ destination: DocumentDestination) -> NoteEditorView { … }
}
```

- **A feature never builds another feature's screen.** It gets a closure that turns a `DocumentDestination` (`WrNavigation`) into a view. That's what removes `SearchFeature` → `NoteEditor`, and will do the same for Documents, the side menu and Settings.
- **The container is a struct over the session, made in a view's body** (`AppContainer(session: session).searchScreen()`). It reads the session each time, so SwiftUI observation still redraws the screens when the space or workspace changes, and there's no second object to keep in sync. While services still live in `AppSession`, it only forwards them. When they move out (step 7) it can become an `@Observable` class that owns them and is put in the environment.
- **`documentScreen` is shared.** `DocumentsFeature` will use the same function in step 7, with its `rootTitle`.
- Unit tests build a `Dependencies` value with fakes instead of a whole session.

## 6. Packaging

Recommended: **one package per layer** (`Core`, `Editor`, `Features`, `Flows`), many targets in each, as today.

- In Swift a target is the module and the access-control boundary, so targets give the same isolation as Gradle modules.
- `swift test --filter WrDocumentsTests` and Xcode's per-target build already only build what a target needs.
- About 35 targets in 4 manifests is easier to maintain than 35 `Package.swift` files.

Switch to one package per module only if build times show that resolving a large package is the bottleneck, or if a module should be published on its own.

Each library target gets its own test target (`WrDocumentsTests`, `EditorFeatureTests`, …). Today's tests move with their code: `SyncTests`, `WorkspaceFolderSyncTests`, `DocumentsTests` → `WrDocumentsTests`; `OllamaTests`, `AppleIntelligenceTests` → `WrLocalAITests`; `WebPresentation*Tests` → `WrPresentationsTests`; `ComposeDatabaseImportTests` → `WrPersistenceTests`; `NoteEditorTests` → `EditorFeatureTests` (except `WritingAgentTests` → `WritingAgentFeatureTests`); `LocalAiConfigTests`, `PaywallTests` out of `AuthFeatureTests` into the tests of their new modules.

## 7. Steps

Each step builds, passes `swift test` in every package and `xcodebuild build -project iosAppNat.xcodeproj -scheme iosAppNat` for iOS and macOS, and is one commit. All steps stay on the `modularization/persistence-core` branch and are merged into `main` together, as one PR. Moves come first and are separate from edits, so `git log --follow` keeps history.

Order: start with the protocols everything depends on, then try the new wiring (§5) on one small feature before applying it everywhere. Split a big file only when its parts go to different modules; splitting files that move whole (`Sync`, `LocalDocumentsRepository`) or stay put (`FolderContentsView`, `NoteEditorViewModel`, `WrComponents`) is worth doing but unblocks nothing, so it comes last.

0. **Measure** *(optional, before step 1)*: add `scripts/check-module-deps.sh` in report-only mode, listing each target's imports and the forbidden edges of §4, so each step shows the count going down.
1. **`WrPersistenceCore`** — ✅ done (branch `modularization/persistence-core`). Moved `DocumentsRepository` (with `MoveError`, `SearchResults` and the default implementations), `StepStore`, `WebPresentationStoring` and `WorkspaceFolderStore`. `RemoteDocumentsRepository` and `Notification.Name.documentIconChanged` stay in `WrData` (`RemoteDocumentsRepository.swift`). `newDocument(title:parentId:workspaceId:)` became `package`. 25 files got `import WrPersistenceCore`.
2. **`WrNavigation` + Search wired the new way** — ✅ done. `WrNavigation` holds `DocumentsRoute`, `DocumentDestination`, `DocumentsRouter`, `TabPlace` and the `openInNewTab` environment value. There's no `DocumentsRouting` protocol, because Search needs only the route type; add one if a feature needs to drive the router without owning it. `open(tag:)`, `folderShown` and `contentsChanged` became public. `SearchFeature` takes `SearchDependencies` and depends only on `WrModels`, `WrNetwork`, `WrPersistenceCore`, `WrDesign` and `WrNavigation`: no `DocumentsFeature`, `NoteEditor`, `WrData` or `WrSession`. The app links `WrNavigation` and `NoteEditor` (and references the `Editor` package). §5 updated.
3. **Split the rest of `WrData`**, one new module per commit, from the bottom up: `WrUtils` + `WrTutorials` (✅ done: `MarkdownToDocument` → `WrUtils`, with its tests in `WrUtilsTests`; the tutorial JSON, `Tutorials.documents(workspaceId:)` and `EasterEggs` → `WrTutorials`) → `WrPersistence` (✅ done: `SQLiteDatabase`, `ComposeDatabase`, `LocalDocumentsRepository` and its `WorkspaceFolderStore` conformance; `folderFromFile`/`documentFromFile` and `tombstonedIds` became `package`; `Notification.Name.documentIconChanged` moved to `WrPersistenceCore`, since both repositories post it; `ComposeDatabaseImportTests`, `EraseLocalCopyTests` and `StepDepthTests` → `WrPersistenceTests`; the mixed tests stay in `WrDataTests` with `@testable import WrPersistence`) → `WrAuthCore` (✅ done: `AuthAPI`, `WorkspacesAPI`; neither `WrData` nor its tests need it, only `WrSession`, `AuthFeature` and their tests; the billing calls are still in `AuthAPI`) → `WrBilling` (✅ done: `subscription()` and `billingPrices(languages:)` moved from `AuthAPI` to a new `BillingAPI`, which `AppSession` exposes as `billingAPI` for the paywall) → `WrAuthCore` → `WrBilling` → `WrAI` (✅ done: `AiStreaming`, `AiCommand`, `AiProvider`, `AiCommandPrompts`, `AiStreamError`, `AiTasks`, `AiPrompts` (members now `package`); `AiTasksTests` → `WrAITests`. `AiResolver` was added in step 7) → `WrLocalAI` (✅ done: `OllamaAPI`, `OllamaAi`, `AppleIntelligenceAi`, `LocalAiAutoConfigAPI` and `LocalAiConfigController` (from `WrSession`); `OllamaTests`, `AppleIntelligenceTests` → `WrLocalAITests`. `WrData` no longer needs any of it. `AiResolver` deferred to step 7, where `AppSession`'s services move to the container) → `WrGenAI` (✅ done: `AiAPI`, `WritingAgentAPI`, `EquationAPI`, `HeaderImagesAPI`; self-contained, `WrData` doesn't use them; `AiStreamTests` stays in `WrNetworkTests` with its helpers) → `WrPresentations` (✅ done: `WebPresentationsAPI`, `WebPresentationsRepository`, with their four test files in `WrPresentationsTests`) → `WrDocuments` (✅ done: what was left of `WrData` was exactly the documents module, so `WrData` was renamed to `WrDocuments` and `WrDataTests` to `WrDocumentsTests`. 47 files that no longer used anything from it dropped the import; 19 import `WrDocuments`. Its dependencies are down to `WrModels`, `WrNetwork`, `WrPersistenceCore` and `WrPersistence`). `WrData` no longer exists. Renaming `WrStorage` → `WrConfiguration` is optional and not done: it would touch every importer for a name only.
4. **Theme** — ✅ done. `WrTheme` holds `WrTheme.swift`, `ColorHex.swift` and `ColorScheme+Theme.swift`; `WrDesign` depends on it; 60 files import it, and the app links it. Packages don't check member imports, so a package file that uses only a theme *extension* (for example `.colorTheme(_:)`) compiles without the import; the app target caught one such use.
5. **Move app features out of `Editor`** — ✅ done. `Drawing` → `Features/DrawingFeature`, `NoteEditor` → `Features/EditorFeature`, with their tests (`DrawingFeatureTests`, `EditorFeatureTests`). The `Editor` package is the SDK only (`Writeopia`, `WriteopiaUI`). The app links `EditorFeature` and no longer references the `Editor` package.
6. **New feature modules**: `WritingAgentFeature`, `PresentationsFeature`, `DocumentsGraphFeature` + `WrForceGraph`, `GlobalShellFeature`, `PaywallFeature`. Remove the `SettingsFeature` → `ClaudeCodeFeature` edge.
   - ✅ `SetupFeature` → `Core/WrSetupUI`. Everything in it was shared UI (AI provider, local AI configuration and wizard, Apple Intelligence status, private space folder picker), so it moved to Core whole instead of being split; it's named `WrSetupUI` rather than `WrLocalAiConfigUI` because of the folder picker. `LocalAiSetupView` and `LocalFolderSetupView` stay in `AuthFeature`: they are the steps of its first-run flow. Removes `AuthFeature` → `SetupFeature` and `SettingsFeature` → `SetupFeature`.
   - ✅ `SettingsFeature` → `ClaudeCodeFeature` removed. `SettingsRootView` is generic over a view the app puts at the top of the AI settings; `AppContainer.settingsScreen(onOpenDocument:)` passes `ClaudeCodeSettingsSection`. Generic rather than `AnyView`, so the `Section` stays a direct child of the `Form`, as before.
   - ✅ `WritingAgentFeature` out of `EditorFeature` (allowed edge `EditorFeature` → `WritingAgentFeature`). The agent code never used the editor's types, so only what the editor uses became `package` (three views with their initializers, one constant). `WritingAgentTests` → `WritingAgentFeatureTests`. Their shared `FakeAi` moved to a `WrAITestSupport` target in Core that only test targets use.
   - ✅ `PresentationsFeature`: `PresentationsSheet`, `PresentationsViewModel` (from the editor), `PresentationEditView`, `PresentationEditViewModel` (from Documents), with `PresentationsViewModelTests` and `PresentationEditTests`. `FolderPresentations` and `FolderMenuPresentations` stay in `DocumentsFeature`: they are the folder list and its menu. The test of the editor's presentations button moved to `EditorFeatureTests/EditorPresentationsTests.swift`.
   - ✅ `DocumentsGraphFeature` + `WrForceGraph`. The layout engine (`GraphNodeData`, `GraphLinkData`, `GraphNode`, `GraphSimulation`) is in Core with its 4 tests; `GraphGrouping`, `DocumentsGraphBuilder` and `DocumentsGraphView` are the feature, with the 2 builder tests. The graph used nothing else from Documents; `DocumentsFeature` → `DocumentsGraphFeature` is allowed (it shows the graph route). In step 7 the app can map `.graph` instead, removing that edge.
   - ✅ `GlobalShellFeature`: `SideGlobalMenu`, `SidebarFolders` (iPad sidebar) and `MainDestination`, used only by the app. It depends on `DocumentsFeature` (like `global_shell` → `note_menu` in Compose) for `FolderItem`, the icon buttons, `FolderPresentations` and two view modifiers, now `package`. `AiTasksIndicator` stays in `DocumentsFeature`: the documents list shows it, so moving it would make the edge go both ways.
   - ✗ `PaywallFeature`: not done, on purpose. `PaywallView` uses `AuthLinkButton` of `AuthFeature`, and its tests drive the login → paywall flow through `LoginViewModel`, so a separate module would depend on `AuthFeature` anyway. The Compose app also keeps the paywall in `features/auth` (with `core/billing`). The billing calls it needs are already in `WrBilling`.
7. **Composition root for the other features** — ✅ done: a `Dependencies` struct per feature, one feature per commit; slim `AppSession` as its services move out.
   - ✅ `DocumentsGraphFeature`: `DocumentsGraphView` takes `DocumentsGraphDependencies` (the `DocumentsRepository`) instead of reading `AppSession` from the environment; `FolderContentsView` builds it. The target no longer depends on `WrSession`. The `.graph` route is still shown by `DocumentsFeature`; moving it to the app is part of the Documents step.
   - ✅ `GlobalShellFeature`: `SideGlobalMenu`, `SidebarFolders` and the folder tree take `GlobalShellDependencies` (workspace name, `DocumentsRepository`, `ContentLoadActivity`, and a closure for the published presentations), built by `AppContainer.globalShell()`. The target no longer depends on `WrSession`. The app now links `WrPresentations`, for `presentations()`. The iPad sidebar footer no longer needs `.environment(session)`.
   - ✅ `DocumentsFeature`: `DocumentsRootView` takes `DocumentsDependencies` (built by `AppContainer.documents()`), with closures for the editor and the graph screens, as in Search. `AppContainer.documentScreen(_:rootTitle:)` is shared with Search, and `AppContainer.graphScreen(router:)` builds the graph, so the `DocumentsFeature` → `DocumentsGraphFeature` edge is gone (removed from the allowed edges of the check) and the app links `DocumentsGraphFeature`. The target lists its Core modules instead of `coreProducts`, without `WrSession`. `DocumentsFeature` → `EditorFeature` stays, for `FolderPickerSheet`.
   - ✅ `ClaudeCodeFeature`: `LiveDocuments` reads a `ClaudeCodeDependencies` (`DocumentsRepository`, `WebPresentationPublishing?`) from a closure at each call instead of holding a weak `AppSession`; `AppContainer.claudeCode()` returns nil until the session is `.ready`, as the old check did. `ClaudeCodeServer.configure(appVersion:workspace:)` takes the closure. The target lists its Core modules, without `WrSession`.
   - ✅ `SettingsFeature`: the settings change the session (AI provider, theme, workspace, sign-out) and show the changes live, so they get a `SettingsSession` protocol instead of a struct of values: the state, services and actions they use, with `AppSession: SettingsSession` declared in the app (`AppContainer.swift`). `SettingsRootView(session:)` passes it down; the views that read `AppSession` from the environment take it explicitly, and `OfflineNotice` takes a `signIn` action. The target lists its Core modules, without `WrSession`. When `AppSession`'s services move to the container, the protocol's service members can become a struct.
   - ✅ `AuthFeature`: same approach as Settings, an `AuthSession` protocol (the phase steps it moves through and the services they use). `AppSession` conforms in the app and, for the tests, which drive the flow with a real session, in `AuthFeatureTests`. `SpaceChoiceView`, `AuthFlowView`, `LocalAiSetupView` and `LocalFolderSetupView` take the session instead of reading it from the environment. The tests got a fixed `baseURL` (a `WRITEOPIA_BASE_URL` ending in `/api` in the shell had made them fail).
   - No feature source imports `WrSession` now; only the app and the test targets do.    - ✅ `WrSetupUI`: `LocalAiConfigView` takes the `LocalAiConfigController`, `AiSetupContent` the controller and a binding to the AI provider, and `PrivateSpaceFolderPicker` the folder and a `setFolder` action, instead of reading `AppSession` from the environment. `privateSpaceFolder` and `setPrivateSpaceFolder(_:)` joined `SettingsSession` and `AuthSession`, and `aiProvider` became settable in `AuthSession`. `WrSetupUI` no longer depends on `WrSession`, so only the app and the test targets do.
   - ✅ `AiResolver` in `WrAI`: the choice of the AI (the provider picked or its fallback) is a pure struct with unit tests; `AppSession.resolvedAi` calls it.
   - ✅ The cloud services of the open workspace (writing agent, equations, header images, publishing, web presentations, image uploads, presentation cards) are built by `AppContainer` from `AppSession.onlineWorkspaceId` and `client`, on each read like before. `WrSession` no longer depends on `WrPresentations`; the settings get the header images through `SettingsDependencies`. The synced documents cache, the private space's repository and the local AI stay in `AppSession`: they are state tied to its phases.
   - ✅ The backend APIs (`authAPI`, `workspacesAPI`, `billingAPI`, `aiAPI`) come to the settings and the sign-in flow as plain dependencies (`SettingsDependencies`, `AuthDependencies`). `SettingsSession`/`AuthSession` keep only the session's state (`documents`, `localAiConfig`, `workspaceFolderSync` change with the space or the workspace) and its actions. Step 7 is done.
8. **Flows** — ✅ done: create the `Flows` package with `WideScreenFlow` (`MacMainView`, `MacTabs`, `SideGlobalMenu` wiring) and `CompactFlow` (`MainTabView`); add tests for `MacTabs`/`StoredTabs`.
   - ✅ The `Flows` package, with `WideScreenFlow`: the tabs of the Mac window (`MacTab`, `MacTabs`, `StoredTabs`, `OpenTabs`), the toolbar tabs, `WindowAccessor` and `TabCommands`. A tab goes to its place with the documents repository instead of `AppSession`. `WideScreenFlowTests` covers opening, closing, moving and switching tabs and saving and restoring them per workspace. The module check covers `Flows` (nothing but the app depends on it), and CI runs its tests. `MacTabsView` stays in the app until `MacMainView` moves.
   - ✅ `MacTabsView` and `MacMainView` in `WideScreenFlow`. They get a `WideScreenDependencies` (workspace id, documents, side menu, the Documents/Search/Settings screens, what Claude Code writes through) from `AppContainer.wideScreen()`, as a closure read in their bodies, so they follow the session as before. The Claude Code wiring of the tab in front moved with `MacMainView`; the app only gives it the workspace.
   - ✅ `MainTabView` in `CompactFlow`, with a `CompactDependencies` from `AppContainer.compact()` read in its body like the Mac window. The `Flows` package needs iOS 18, like the app, for the tabs. The app keeps only `WriteopiaNativeApp`, `RootView` and `AppContainer`. Step 8 is done.
9. **Split big files** — ✅ done: that stayed in one module: `FolderContentsView`, `NoteEditorViewModel`, `WrComponents`, `Sync`, `LocalDocumentsRepository`.
   - ✅ `FolderContentsView.swift` (2,120 lines) → `FolderContentsView.swift` (the screen and the tag header), `FolderContentsViewModel.swift`, `DocumentsRootView.swift` (`DocumentsDependencies`, the root and its navigation), `ItemCard.swift` (the card sizes, the cards, `DocumentRow`, the zoom source), `FolderItem+Order.swift` (titles, dates and sorting of the items) and `PresentationCardActions.swift` (the actions of a published presentation's card, and the unpublishing it asks about). The code moved as it was; each file imports only what it uses. `PresentationUnpublishing` is no longer `private`, since the screen uses it from another file.
   - ✅ `WrComponents.swift` (1,566 lines) → one file per section of the components: `WrButton`, `WrFeedback` (pill, radio, spinner, progress bar, status banner), `WrContent` (chip, check item, divider, brand mark, dialog header, title block), `WrSurfaces` (card, onboarding screen and its keyboard handling), `WrSelection` (option and tier cards, provider and workspace rows, empty state) and `WrSpaceCard`. `WrComponents.swift` keeps the shared environment values. The code moved as it was; only `WrSurfaces` imports UIKit.
   - ✅ `NoteEditorViewModel.swift` (1,197 lines) → the class with its state, init and shared helpers, and one extension file per section: `+Tags` (with the `LiveTagger` conformance), `+Selection`, `+Media` (images, drawing, equations), `+Menu` (delete, favorite, move, the menu), `+Publish`, `+Search` (link cards, search in the document) and `+Persistence` (saving and sync). The stored properties of the tags and the menu moved into the class, since extensions can't hold them. Members the sections share went from `private` to internal (`private(set)` to `internal(set)`): still invisible outside `EditorFeature`.
   - ✅ `Sync.swift` (1,270 lines) → one file per section: `DocumentMerger.swift`, `ConflictHandlers.swift` (folder and tag conflicts), `SyncAPI.swift`, `DocumentStepSync.swift` (with its events and scope) and `SyncedDocumentsRepository.swift` (with `DocumentSyncing` and `LinkCardDescribing`). The code moved as it was, with no change of access; each file imports only what it uses.
   - ✅ `LocalDocumentsRepository.swift` (1,263 lines) → the class with its state, init, shared helpers and meta, and one extension file per group of sections: `+Documents` (the `DocumentsRepository` API and the edit menu), `+Selection`, `+Steps` (the step store and the step tombstones), `+Presentations`, `+SyncAccess` (pending favorites and the direct access the sync uses), `+Schema`, `+Tags` and `+Reset`. Members the sections share went from `private` to internal: still invisible outside `WrPersistence`. Step 9 is done, and so is the plan.
10. **Enforce** — ✅ done, ahead of steps 7–9. The check runs in CI and passes; it found three imports their targets didn't declare (now declared). `README.md`'s tree is updated as modules move.

## 8. Risks

- **`@MainActor` default isolation**: every target uses `.defaultIsolation(MainActor.self)` except `WrModels` and `Writeopia`. A protocol module must use the same isolation as the types conforming to it, so `WrPersistenceCore` is main-actor like `WrData`. Keep modules with no conformers elsewhere (`WrUtils`, `WrForceGraph`) non-isolated so they stay usable off the main actor.
- **`WrPersistenceCore` depends on `WrNetwork`**, only because the default implementations of `DocumentsRepository` throw `APIError.notFound` and callers catch it. Follow-up: move `APIError` (or a `RepositoryError`) lower, then drop the edge.
- **`internal` becomes cross-module**: code that used `internal` types across what are now module lines (for example `ServerResponse` in `WorkspacesAPI`, `StatusResponse` in `AuthAPI`, `ComposeDatabase`, `SQLiteDatabase`) needs `package` access (Swift 5.9+) rather than `public`, so it stays out of the public API.
- **Extension conformances across modules**: `WorkspaceFolderSync.swift` adds `WorkspaceFolderStore` conformances to `LocalDocumentsRepository` and `SyncedDocumentsRepository`. Put each conformance in the module that owns the type, next to the type.
- **Resources**: `Bundle.module` lookups for tutorials change module; check the private-space first-run tutorial after step 4.
- **Xcode project**: the app target links package products by name; each step that renames or adds a product updates `iosAppNat.xcodeproj` (build file, Frameworks phase, `packageProductDependencies`, product dependency; a new package also needs a `XCLocalSwiftPackageReference`). App files are in synchronized folders, so new files need no project change.
- **`MemberImportVisibility` is on in the app target**: an app file must import the module that defines each member it uses (for example `WrModels` for `User.isPremium`), not only the module of the value. Packages don't have it on yet, so a package can build while the app doesn't: build the app at every step.
- **The UI smoke test `testPrivateSpaceDocumentsSearchAndSettings` already fails on `main`** (line 26: the welcome document isn't found in the Documents tab), so it can't confirm a step until it's fixed. It also only types in the search field and never opens a result; extend it to open one once it passes.
- **Behaviour while splitting `AppSession`**: services are rebuilt when the space or workspace changes today; the container has to keep the same timing (the session generation counter guards stale async results).
