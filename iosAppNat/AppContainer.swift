import AuthFeature
import ClaudeCodeFeature
import DocumentsFeature
import DocumentsGraphFeature
import EditorFeature
import GlobalShellFeature
import SearchFeature
import SettingsFeature
import SwiftUI
import WrModels
import WrNavigation
import WrPresentations
import WrSession

/// Where the app builds what each feature needs, like the `*Injector` classes of the Compose
/// app: features get their dependencies from here instead of reading `AppSession`.
///
/// It reads the session every time, so a view calling it in its body is redrawn when the space
/// or the workspace changes, and gets the services of the new one.
@MainActor
struct AppContainer {
    let session: AppSession

    // MARK: - Search

    func search() -> SearchDependencies<NoteEditorView> {
        SearchDependencies(documents: session.documents) { destination in
            documentScreen(destination)
        }
    }

    /// The search tab, started again for a new workspace or when the documents are reloaded.
    func searchScreen() -> some View {
        SearchRootView(dependencies: search())
            .id("\(session.workspace?.id ?? "")-\(session.documentsVersion)")
    }

    // MARK: - Side menu

    /// The side menu and the folder tree, for the open space and workspace.
    func globalShell() -> GlobalShellDependencies {
        GlobalShellDependencies(
            workspaceName: session.workspace?.name,
            documents: session.documents,
            contentLoad: session.contentLoad
        ) { [session] in
            session.presentationCards?.presentations() ?? []
        }
    }

    // MARK: - Claude Code

    /// What Claude Code writes through; nil while the app shows no workspace.
    func claudeCode() -> ClaudeCodeDependencies? {
        guard case .ready = session.phase else { return nil }
        return ClaudeCodeDependencies(documents: session.documents, webPresentations: session.webPresentations)
    }

    // MARK: - Settings

    /// The settings, with the Claude Code switch at the top of the AI settings (it shows on the
    /// Mac only). `onOpenDocument` shows a document the settings created.
    func settingsScreen(onOpenDocument: @escaping (WrDocument) -> Void) -> some View {
        SettingsRootView(session: session, onOpenDocument: onOpenDocument) { ClaudeCodeSettingsSection() }
    }

    // MARK: - Documents

    func documents() -> DocumentsDependencies<NoteEditorView, DocumentsGraphView> {
        DocumentsDependencies(
            workspaceId: session.workspace?.id,
            documentsVersion: session.documentsVersion,
            workspaceName: session.workspace?.name,
            preferences: session.preferences,
            documents: session.documents,
            aiClient: session.aiClient,
            presentationCards: session.presentationCards,
            presentationEditor: session.webPresentations as? WebPresentationEditing,
            aiTasks: session.aiTasks,
            documentScreen: { destination, rootTitle in documentScreen(destination, rootTitle: rootTitle) },
            graphScreen: { router in graphScreen(router: router) }
        )
    }

    /// The Documents tab. `router` is shared with the side menu, which navigates it too.
    func documentsScreen(router: DocumentsRouter) -> some View {
        DocumentsRootView(router: router, dependencies: documents())
    }

    /// The graph of the workspace; what is picked in it opens in `router`.
    func graphScreen(router: DocumentsRouter) -> DocumentsGraphView {
        DocumentsGraphView(
            dependencies: DocumentsGraphDependencies(documents: session.documents),
            onOpenDocument: { document in router.open(document: document) },
            onOpenFolder: { [session] folder in Task { await router.open(folder: folder, repository: session.documents) } },
            onOpenTag: { tag in router.open(tag: tag) }
        )
    }

    /// The editor of a document, with the services of the open space. `rootTitle` names the
    /// root folder in it; nil is "Documents".
    func documentScreen(_ destination: DocumentDestination, rootTitle: String? = nil) -> NoteEditorView {
        NoteEditorView(
            documentId: destination.id,
            title: destination.title,
            repository: session.documents,
            aiClient: session.aiClient,
            publishing: session.publishing,
            imageUploader: session.imageUploader,
            isPremium: session.user?.isPremium ?? false,
            webPresentations: session.webPresentations,
            writingAgent: session.writingAgent,
            imageGenerator: session.writingAgent,
            headerImages: session.headerImages,
            equations: session.equations,
            loadActivity: session.contentLoad,
            searchQuery: destination.searchQuery,
            rootTitle: rootTitle ?? String(localized: "Documents")
        ) { link in
            destination.push(.document(id: link.id, title: link.title ?? "Untitled"))
        }
    }
}

/// The settings and the sign-in flow read and change the session through `SettingsSession` and
/// `AuthSession`, which list only what each uses; `AppSession` has all of it already.
extension AppSession: SettingsSession, AuthSession {}
