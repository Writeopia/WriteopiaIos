import ClaudeCodeFeature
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

    // MARK: - Settings

    /// The settings, with the Claude Code switch at the top of the AI settings (it shows on the
    /// Mac only). `onOpenDocument` shows a document the settings created.
    func settingsScreen(onOpenDocument: @escaping (WrDocument) -> Void) -> some View {
        SettingsRootView(onOpenDocument: onOpenDocument) { ClaudeCodeSettingsSection() }
    }

    // MARK: - Documents

    /// The editor of a document, with the services of the open space.
    func documentScreen(_ destination: DocumentDestination) -> NoteEditorView {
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
            searchQuery: destination.searchQuery
        ) { link in
            destination.push(.document(id: link.id, title: link.title ?? "Untitled"))
        }
    }
}
