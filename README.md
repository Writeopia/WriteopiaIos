# WriteopiaIos — native iOS and macOS app

A SwiftUI version of the Writeopia app for iOS and, from the same target, macOS. The `iosApp` of the [Writeopia](https://github.com/Writeopia/Writeopia) repository hosts the Compose Multiplatform UI; this one is fully native and talks to the Writeopia API gateway (`https://writeopia.io`) directly.

This app lived in the `iosAppNat` folder of the Writeopia repository until December 2026 (the Xcode project and its target keep that name). The Kotlin classes, the Compose app and the backend named in this file are in that repository.

Requirements: Xcode 26+ (Swift 6.2 toolchain). Deployment targets iOS 17 and macOS 26. The iOS app uses Firebase Crashlytics (see [Crash reports](#crash-reports)).

```
WriteopiaIos/
├── iosAppNat.xcodeproj
├── iosAppNat/            App target (iOS + macOS): entry point, RootView (phase router),
│                         AppContainer (builds what each feature and flow needs), macOS
│                         entitlements and Info.plist
├── iosAppNatUITests/     XCUITest smoke tests (no backend needed)
└── Packages/
    ├── Core/             Local package with the core modules (see MODULARIZATION_PLAN.md)
    │   ├── WrModels           Domain models (User, Workspace, Folder, WrDocument, StoryStep, AI…)
    │   ├── WrUtils            Pure helpers over the models (Markdown → document)
    │   ├── WrStorage          Keychain token store, UserDefaults preferences
    │   ├── WrNetwork          APIClient (bearer auth, one-shot token refresh with rotation), errors
    │   ├── WrPersistenceCore  DocumentsRepository and the store protocols
    │   ├── WrTutorials        The tutorial notes of a new private space, easter eggs
    │   ├── WrPersistence      SQLite database: the private space and the cache of the open space
    │   ├── WrAuthCore         AuthAPI, WorkspacesAPI
    │   ├── WrBilling          Subscription and prices
    │   ├── WrDocuments        Remote repository, sync with the backend and with a folder of files,
    │   │                      media upload, publishing
    │   ├── WrPresentations    Web presentations: generating, editing, the local cards
    │   ├── WrAI               AiStreaming, the commands and providers, background AI tasks
    │   ├── WrGenAI            The backend's AI: commands, writing agent, equations, header images
    │   ├── WrLocalAI          Apple Intelligence, Ollama / llmman and its configuration
    │   ├── WrSession          AppSession: app phase, space, user, workspace, theme and shared services
    │   ├── WrDesign           Colors, buttons, text fields, state overlays
    │   ├── WrNavigation       Routes, the documents router, the tab places
    │   └── WrSetupUI          Shared by the first-run setup and Settings: AI provider, local AI
    │                          (Ollama / llmman) configuration, Apple Intelligence status, folder
    ├── Editor/           Local package with the text editor SDK, split like the Kotlin SDK
    │   ├── Writeopia     Editing logic: StoryState, Action, ContentManager (line break,
    │   │                 erase, delete, move), FocusHandler, SpansHandler, WriteopiaManager
    │   └── WriteopiaUI   WriteopiaStateManager (observable state), StepsModifier (SPACE /
    │                     ON_DRAG_SPACE between steps), drawers per step type, WriteopiaEditor
    ├── Features/         Local package with the feature modules
    │   ├── EditorFeature     NoteEditorViewModel (counterpart of NoteEditorKmpViewModel) and screen
    │   ├── WritingAgentFeature  Suggestions of the writing agent while writing, in the editor
    │   ├── DrawingFeature    Free drawing: DrawingData/Stroke models (same JSON as Android),
    │   │                     canvas, drawing editor and the preview shown in documents
    │   ├── AuthFeature       Space choice, login, register, email confirmation,
    │   │                     password recovery (email → code → new password), workspace choice
    │   ├── DocumentsFeature  Folder/document grid (drag items onto a folder to move them, slide
    │   │                     cards to select them: favorite, AI summary, copy, delete),
    │   │                     new folder/document; documents open in the EditorFeature
    │   ├── DocumentsGraphFeature  The graph of the documents around their folders or tags
    │   ├── PresentationsFeature   Making a web presentation of a document, editing its slides, sharing it
    │   ├── GlobalShellFeature     Side menu of the wide layouts, folder tree of the iPad sidebar
    │   ├── SearchFeature     Debounced search (backend or local files)
    │   └── SettingsFeature   General (color theme, folder on Mac), Teams, AI (provider, local AI,
    │                         cloud usage), Account
    └── Flows/            Local package with the layouts of the app, which put the screens together
        ├── WideScreenFlow    The Mac window (MacTabsView, MacMainView): its tabs, saved per
        │                     workspace, the side menu, the screens the app gives, Claude Code
        └── CompactFlow       iPhone and iPad (MainTabView): the tabs, the iPad's sidebar with
                              the folder tree
```

## Crash reports

The iOS app sends crash reports to Firebase Crashlytics, only while a connected workspace is open. The Mac app doesn't have it.

- Nothing is sent from the private space, before a space is chosen or after signing out: `CrashReportsGate` (`WrSession`) doesn't even start Firebase until `AppSession.onlineWorkspaceId` is set, turns the collection off when it goes away, and deletes the crashes kept on the device meanwhile. The Android app has the same gate.
- Firebase stays in the app target (`FirebaseCrashReporter`), linked on iOS only. The packages know the `CrashReporter` protocol.
- The configuration isn't in the repository. Download `GoogleService-Info.plist` of the iOS app (`io.writeopia.WriteopiaNative`) from the Firebase console into `iosAppNat/`. Without it the app builds and works, with no crash reports. Debug builds never send them.
- The TestFlight workflow takes the file from the secret `GOOGLE_SERVICE_INFO_PLIST_BASE64` and uploads the dSYMs, so the reports are readable. Archives made by hand from Xcode need their dSYMs uploaded in the Firebase console.

## Flow

`AppSession.phase` drives `RootView`:

- `spaceChoice`: pick the **private space** (offline, documents stored in Application Support) or the **open space** (online).
- `offlineSetup`: on the Mac only, the first-run setup of the desktop app after choosing the private space: the AI (Apple Intelligence or a local model through Ollama / llmman, with the same "Auto configure" wizard and manual configuration as the Compose app) and then the folder of the workspace. Both can be changed later in Settings.
- `signedOut`: login, with register and password recovery.
- `emailConfirmation`: shown after registering, or when logging in with an unconfirmed email.
- `chooseWorkspace`: list or create team workspaces.
- `ready`: tabs for Documents, Search and Settings.

From Settings > Account, the private space offers **Sign in** and **Switch space**. The open space offers Change workspace, Switch space, Change password, Sign out and Delete account.

## Running

Open `iosAppNat.xcodeproj` and run the `iosAppNat` scheme on an iPhone, an iPad or **My Mac** (the product is `Writeopia.app` there). To point the app at another gateway, set the `WRITEOPIA_BASE_URL` environment variable in the scheme; `LOCAL_AI_URL` overrides where Ollama is looked for.

## macOS

The Mac app is the same target with the `macosx` platform: App Sandbox, hardened runtime, outgoing network, user-selected files and app-scope bookmarks (`macOS.entitlements`), and `NSAllowsLocalNetworking` (`macOS-Info.plist`) for a local AI on an IP address. It shows the auth and setup flows of the desktop app and the sidebar shell (`MacMainView`: the landscape `SideGlobalMenu` in a `NavigationSplitView`, then documents, search and settings).

The editor is the same as on iOS. Each step is an `NSTextView` (`WriteopiaUI/StepTextView+macOS.swift`) with the native spell check and input methods; Return, Backspace at the start, Up and Down at the first or last line, Tab (accepts AI suggestions) and Shift+Up/Down (grows the line selection) go to the state manager, like the key handling of the Compose desktop app. The side options of the landscape layout replace the bottom menu: Page (lock, font, delete), Text (bold, italic, underline, link, highlights, checkbox, list, code block, box, card, headings, drawing, image from a file), Export (JSON and Markdown through a save panel, publish) and AI. Steps are reordered by dragging the grip, which shows on hover; clicking the grip selects the line. Shortcuts: Cmd+B/I/U, Cmd+Shift+B (box), Cmd+- (list item), Cmd+Shift+A (select all lines), Cmd+L (link the selected lines to a new page), Cmd+K (ask the AI), Esc (clear the selection, stop the AI), Cmd+C/X on selected lines.

- **Private space folder**: chosen with the file importer and kept as a security-scoped bookmark. The database (`writeopia.sqlite`, single file, no WAL) is created in that folder; files already there are left alone. Documents in the previous location are not moved.
- **Local AI**: `OllamaAPI` (`/api/tags`, `/api/pull`, `/api/delete`, `/api/generate` streaming) and `OllamaAi` answer the editor commands with the same prompts as the cloud; `LocalAiConfigController` in the session keeps the URL, the model and a running download; the wizard asks the backend for `/api/ai/local-config` (built-in defaults offline) and probes Ollama and llmman.
- Build and test from the command line: `swift test` in each package, and `xcodebuild build -project iosAppNat.xcodeproj -scheme iosAppNat -destination 'platform=macOS'`.

## Documents list

- Slide a card sideways to select it, like the Compose notes list (`SwipeBox`); several can be selected. The selection menu mirrors `NotesSelectionMenu`: **Copy** (documents with new ids; folders with what's inside), **Favorite** (or remove from favorites when all are), **AI Summary** (open space: the selected documents as Markdown are sent to `/api/ai/summary` and the answer becomes a new document in the folder; the Compose app uses local AI for this), **Delete** (after confirmation; folders with their contents; synced like single deletions) and an "N selected ✕" chip.

## Editor

Documents open in an editable editor. Supported step types: `TITLE`, `TEXT`, `CODE_BLOCK`, `IMAGE`, `CHECK_ITEM`, `UNORDERED_LIST_ITEM`, `DIVIDER`, `DOCUMENT_LINK`, `AI_ANSWER`, `LOADING`, `SPACE` and `ON_DRAG_SPACE`. Other types (spreadsheets, videos...) are kept in the document but not drawn.

- Text is edited in place. Return splits a step (the title continues as a paragraph, lists and checklists continue as items, also from an empty item). Backspace at the start merges into the previous line, turns a list item into a paragraph (the way to leave a list), or removes a divider/link above.
- Existing spans (bold, italic, underline, highlights, links) are drawn and follow the text as it's edited. Bold, italic, underline, highlights (yellow, green, red) and links can be applied to the selected text from the menu. Comments aren't supported.
- Hold the grip on the left of a step and drop it on another step or space to reorder.
- Slide a line sideways to select it (slide again to unselect), like the SDK's `SwipeBox`. Several lines can be selected. While lines are selected, the bottom menu becomes the selection menu of the SDK's `EditionScreen`: AI on the selected lines, bold/italic/underline, checkbox, list item, code block, Box/Card, Title/SubTitle/Header, link to a new page, copy (plain and rich text), cut, delete, and an "N selected ✕" chip that shows the count and clears the selection.
- A bottom menu mirrors the Compose editor (AI, bold, italic, underline, highlight, link, drawing, image, undo, redo). Everything works except undo and redo, which are placeholders.
- AI (open space only) opens a dialog to apply a command to the document or the line with the cursor: Prompt, Summary, Action Points, FAQ and Tags. The answer streams from `/api/ai/*` (Server-Sent Events) into an `AI_ANSWER` step, with a `LOADING` step until it starts.
- **Image** opens the photo picker. The image is saved on the device as a JPEG (at most 2048 px) and added where the cursor is, like the SDK's `addImage`: after the title, in place of an empty line, or after the current line (at the end with no cursor). In the open space it's uploaded to `/api/media/upload` and the step switches from the local `path` to the returned `url`; if the upload fails it stays local. Long press an image to delete it.
- **Drawing** opens a full screen canvas (pen, highlighter, eraser, 11 colors, 5 widths, undo, clear) like the Compose drawing feature. Saving adds a `DRAWING` step (type 100) at the end of the document with the strokes as JSON in its text, in the same format as Android. In the document the drawing is cropped to its strokes; tap it to edit, long press to delete.
- The top right menu mirrors `NoteGlobalActionsMenu` of the Compose app:
  - **Lock document**: read-only mode (text, checkboxes, dragging, selection and the bottom menu are disabled); a lock shows next to the title.
  - **Font**: System, Serif, Monospace or Cursive, remembered for every document.
  - **Export as Json / Markdown**: writes `{"data": <document>}` or the SDK's Markdown to a file and opens the share sheet.
  - **Publish to Web**: for premium users in the open space, publish/unpublish (`/document/{id}/publish`, `/unpublish`, `/published`) and copy the `https://app.writeopia.io/site/<id>` link. Others see the "Premium Feature" dialog, as in the Compose app. The backend doesn't send the user tier yet, so everyone currently counts as free.

## Writing agent

In an online workspace the editor has the writing agent of the Kotlin apps (`Packages/Features/Sources/WritingAgentFeature`). Each time the number of sentences of the line with the cursor changes, the backend (`/api/ai/writing-suggestions`, Jev through TypeSafe) is asked which actions the writer wants, and the confident ones show in a box at the bottom right: code block (one code block step per line), bullet list, checklist, linked document, image, drawing, section heading, callout, TL;DR and conclusion. Opening a document asks once about the whole document. Spreadsheets aren't drawn by this editor, so that suggestion is never shown. Two offers are decided on the device: a document with text but no title is offered a title, and a document in the root folder is offered **Move to a folder**, which opens a dialog where the backend (`/api/ai/folder-suggestions`) ranks the first ten root folders and the user picks one, or lets the AI name and create a new folder. The text the actions write comes from the AI in use (Apple Intelligence, the cloud or Ollama); the image is drawn by the cloud (`/api/ai/image`), with a loading block where it will go, or the image picker opens when the cloud can't answer. The box folds into an "AI suggestions" badge with a count, to focus on the text, and its X hides the suggestions until the next sentence.

## Persistence and sync

Mirrors the Compose app (`DocumentLoadUseCase`, `DocumentMerger`, `FolderSync`, the conflict handlers and `OnUpdateStoryStepSyncTracker`).

- **Storage**: a SQLite database per space, with a schema that mirrors the Compose app (`document`, `story_step`, `folder`). The private space lives in `Application Support/Writeopia/PrivateSpace/writeopia.sqlite`; each workspace of the open space has a local cache in `Application Support/Writeopia/Workspaces/<id>/writeopia.sqlite`. Each step is a row (its content as JSON), so an edit writes only the steps that changed. Documents keep `lastUpdatedAt` / `lastSyncedAt`, and steps their own `lastUpdatedAt`. JSON files from earlier versions are imported once and moved to `imported-json/`.
- **Opening a folder** shows the cache right away, then syncs it: `POST /api/docs/workspace/document/folder/diff`, conflicts settled like the Compose app (the copy updated last wins, documents deleted on this device aren't brought back), local changes sent with `POST /api/docs/workspace/document` and `/folder`, and the result shown. Synced items the backend no longer has in the folder are removed (deleted or moved on another device). Pull to refresh syncs again.
- **Opening a document** shows the local copy, then merges the backend copy (`GET .../document/{id}`): steps matched by id, the newest wins, steps from both sides kept. The merge replaces what's shown only if nothing was typed yet.
- **Editing** saves on the device on every change (only the changed steps, like the Compose app's `OnUpdateDocumentTracker`), and sends the changed and deleted steps with `POST .../document/{id}/steps/sync` after 2 s without typing, and when leaving the editor. When a push fails, the document stays outdated and the next folder sync sends it whole.
- New documents and folders are created locally with their final id and sent right away when possible.
- **Deleting** a document (editor menu > Delete document) removes it for good in the private space. In the open space it's marked deleted locally (so no sync brings it back), deleted on the backend with `POST .../document/delete`, then removed; when the backend can't be reached, the deletion is sent first thing in the next sync of its folder.

Differences with the Compose app: steps are stamped with their own `lastUpdatedAt` (so merges pick the newest copy of each step instead of always the local one), and a successful `steps/sync` marks the document as synced.

## Translations

The app is in English and Portuguese (`pt`). All the strings are in one String Catalog, `iosAppNat/Localizable.xcstrings`; code in the packages looks them up in the app bundle too.

- In views, literals are translated automatically (`Text("Settings")`, `Button("Save")`, and the `WrDesign` components, which take `LocalizedStringKey`). Text built outside views uses `String(localized:)` (errors, enum titles, the welcome document).
- Counts use plural variations (`"%lld items"` → "1 item" / "3 itens").
- To find new strings, build with `SWIFT_EMIT_LOC_STRINGS=YES`: the compiler writes a `.stringsdata` file per source file (packages included, they set `defaultLocalization: "en"`) with every key and its format specifiers. Add the missing keys and their Portuguese to the catalog.
- To see the app in Portuguese: `xcrun simctl launch <device> io.writeopia.WriteopiaNative -AppleLanguages "(pt)"`, or pick Portuguese in the scheme's App Language.

## Tests

```bash
# Core (runs on macOS)
cd Packages/Core && swift test

# Editor and Features (iOS only)
cd Packages/Editor && xcodebuild test -scheme Editor-Package -destination 'platform=iOS Simulator,name=iPhone 17'

cd Packages/Features && xcodebuild test -scheme Features-Package -destination 'platform=iOS Simulator,name=iPhone 17'

# Flows (the Mac tabs; runs on macOS)
cd Packages/Flows && swift test

# UI smoke tests (they expect a fresh private space: uninstall the app from the simulator first)
xcodebuild test -project iosAppNat.xcodeproj -scheme iosAppNat -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Mac app outside the App Store

The Mac app ships in two builds of the same code. Both are signed in to the same backend, and a subscription bought in one works in the other and on every platform:

| | App Store | Outside the App Store |
| --- | --- | --- |
| Target / scheme | `iosAppNat` | `WriteopiaDirect` (macOS only, Swift condition `DIRECT_DISTRIBUTION`) |
| Sells with | StoreKit 2 (`AppStoreBilling`) | Stripe Checkout in the browser (`BillingAPI.checkoutURL`, `returnTo: "app"`), like the Compose desktop app |
| Updates | The App Store | [Sparkle 2](https://sparkle-project.org) (`AppUpdater.swift`, "Check for Updates…" in the app menu) |
| Files | `macOS-Info.plist`, `macOS.entitlements` | `macOS-Direct-Info.plist`, `macOS-Direct.entitlements` |

The app target picks the `SalesChannel` (WrBilling) for the session. `AppContainer.auth()` then gives the paywall either the App Store or Stripe, never both. Apple doesn't allow Stripe to show in the App Store build, and the Direct build never touches StoreKit. With Stripe, the paywall shows Stripe's price as the server writes it. Checkout opens in the browser, and the app asks `/api/auth/subscription` every 5 seconds for 30 minutes, plus once when the app becomes active. Sparkle is linked only by `WriteopiaDirect`, and `AppUpdater.swift` is left out of `iosAppNat`. Both builds have the same bundle id, so they share the Google client, the keychain and the sandbox container: only one can be installed at a time, and switching keeps the documents.

**Sign in with Apple** works differently in the Direct build. Apple gives no Developer ID provisioning profile to an app with the Sign in with Apple capability, so `macOS-Direct.entitlements` doesn't have it. The Direct build opens Apple's page in the browser instead, like the Compose desktop app. It uses the apps' Services ID `io.writeopia.apps` and the backend's relay `https://writeopia.io/api/auth/login/apple/callback`, which sends the answer to `io.writeopia.auth:/apple`, where `ASWebAuthenticationSession` catches it. The backend signs in the same Apple account either way, so people who signed up with Apple in the App Store build can sign in to the Direct build. `AuthDependencies.appleSignInInBrowser` turns this on, and `AppContainer` sets it only under `DIRECT_DISTRIBUTION`.

Run it from Xcode with the `WriteopiaDirect` scheme. The updater starts only when `SPARKLE_PUBLIC_ED_KEY` is set, so local builds never update themselves.

**One-time setup**

1. Sparkle keys: build the scheme once, then run `generate_keys` from `DerivedData/…/SourcePackages/artifacts/sparkle/Sparkle/bin/`. Export the private key with `generate_keys -x sparkle_private_key`, store its content in the repository secret `SPARKLE_PRIVATE_KEY`, and back it up: losing it means users can't receive updates. Store the public key (`generate_keys -p`) in the repository **variable** `SPARKLE_PUBLIC_ED_KEY`.
2. Create the GitHub environment `mac-release`. Protection rules are optional, for example limiting it to tags.
3. Signing and notarization use the TestFlight API key (`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, Admin access). Xcode signs with Developer ID through cloud-managed signing, and `notarytool` notarizes with the same key.
4. Xcode archives with an Apple Development certificate, and only the export signs with Developer ID. Store one of the team's Development certificates with its private key as `DEVELOPMENT_P12_BASE64` (Keychain Access → Export… → `.p12`, then `base64 -i dev.p12`) and `DEVELOPMENT_P12_PASSWORD`. Without it, each run on a fresh Mac makes Xcode create a new Development certificate, until the team reaches Apple's limit.
5. Optional: a Developer ID Application certificate with its private key, as `DEVELOPER_ID_P12_BASE64` and `DEVELOPER_ID_P12_PASSWORD`, so the DMG is signed too. Only the Account Holder can create one.
6. WriteopiaScripts2 lets this repository act as `github-actions-mac-release` through Workload Identity (`workload-identity.tf`). That account may only write the two download buckets and invalidate the CDN cache.

**Each release**

```bash
git tag mac-v1.6.0 && git push origin mac-v1.6.0
```

You can also start "Release Mac app (outside the App Store)" by hand from the Actions tab, with a version. The workflow takes the build number from the appcast: its highest build plus one, so the number always grows. It then runs `scripts/release-mac-direct.sh` with `PUBLISH=1`, which:

- archives the app, exports it with Developer ID, then notarizes and staples it;
- makes the DMG, which is signed and notarized when the certificate is given;
- writes `appcast.xml`, keeping the previous entries;
- uploads the DMG and then the appcast, the same way the desktop app's `.deb` is published:
  - `gs://writeopia-apps-download2/mac/` holds the canonical copy and keeps every DMG;
  - `gs://writeopia-landing-page/apps-download/mac/` is served as `https://writeopia.io/apps-download/mac/`, and the landing page deploy leaves `apps-download/` alone;
- invalidates the appcast in the CDN;
- copies the DMG to `https://writeopia.io/apps-download/mac/Writeopia.dmg`, the address of the landing page's download button. That copy is replaced by each release; the numbered DMGs never are.

A DMG is never replaced, so every release needs a new version. The app reads its updates from `https://writeopia.io/apps-download/mac/appcast.xml`. Never move that address: every installed copy has it.

On a Mac, the same script runs with Xcode's account, a Developer ID certificate in the keychain and a notarytool profile. See its header.

**Homebrew** follows by itself. Every hour, the workflow of [Writeopia/homebrew-tap](https://github.com/Writeopia/homebrew-tap) reads the appcast, and when it finds a newer version, writes `Casks/writeopia.rb` with that version and sha256 and commits it. The native app takes over the `writeopia` cask, which installed the Compose desktop app until now. People install it with `brew install --cask writeopia/tap/writeopia`. The cask has `auto_updates true`, so a plain `brew upgrade` leaves updates to Sparkle, and people on the old Compose cask move with `brew upgrade --cask --greedy writeopia`.

## Releasing to TestFlight

The `TestFlight` workflow (`.github/workflows/testflight.yml`) archives the iOS app and the Mac app and uploads both to App Store Connect, in two jobs that do not depend on each other. Push a version tag to release that version:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

It can also be started by hand from the Actions tab, with an optional version. The build number is the run number plus 100, so it grows with every upload. Xcode signs the build with an App Store Connect API key (Admin access), kept in the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8`. The team (`XS9T33P62D`) needs a registered iPhone and a registered Mac, because Xcode signs each archive for development before it re-signs it for the App Store. The project signs the Mac app ad hoc in Debug and with the team in Release; `local-mac-os.sh` builds Release ad hoc, so it needs no account.
