import AuthFeature
import ClaudeCodeFeature
import DocumentsFeature
import DocumentsGraphFeature
import EditorFeature
import GlobalShellFeature
import PresentationAssistantFeature
import SearchFeature
import SettingsFeature
import SwiftUI
#if os(macOS)
import WideScreenFlow
#else
import CompactFlow
#endif
import WrBilling
import WrDocuments
import WrGenAI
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
            contentLoad: session.contentLoad,
            presentations: { [self] in presentationCards?.presentations() ?? [] },
            presentationLink: { [self] presentation in
                guard let presentationCards else { return presentation.url }
                return try await presentationCards.link(for: presentation)
            },
            localPresentations: session.localPresentations
        )
    }

    // MARK: - Claude Code

    /// What Claude Code writes through; nil while the app shows no workspace.
    func claudeCode() -> ClaudeCodeDependencies? {
        guard case .ready = session.phase else { return nil }
        return ClaudeCodeDependencies(documents: session.documents, webPresentations: webPresentations)
    }

    // MARK: - Flows

    #if os(macOS)
    /// The Mac window: its tabs, the side menu and the screens. Claude Code holds the session
    /// weakly and reads it each time it writes.
    func wideScreen() -> WideScreenDependencies<some View, some View, some View> {
        WideScreenDependencies(
            workspaceId: session.workspace?.id,
            documents: session.documents,
            shell: globalShell(),
            claudeCode: { [weak session] in session.flatMap { AppContainer(session: $0).claudeCode() } },
            documentsScreen: { router in documentsScreen(router: router) },
            searchScreen: { searchScreen() },
            settingsScreen: { onOpenDocument in settingsScreen(onOpenDocument: onOpenDocument) }
        )
    }
    #else
    /// The tabs of the iPhone and the iPad, the iPad's sidebar and the screens.
    func compact() -> CompactDependencies<some View, some View, some View> {
        CompactDependencies(
            workspaceName: session.workspace?.name,
            shell: globalShell(),
            documentsScreen: { router in documentsScreen(router: router) },
            searchScreen: { searchScreen() },
            settingsScreen: { onOpenDocument in settingsScreen(onOpenDocument: onOpenDocument) }
        )
    }
    #endif

    // MARK: - Settings

    /// The settings, with the Claude Code switch at the top of the AI settings (it shows on the
    /// Mac only). `onOpenDocument` shows a document the settings created.
    func settingsScreen(onOpenDocument: @escaping (WrDocument) -> Void) -> some View {
        SettingsRootView(
            session: session,
            dependencies: SettingsDependencies(
                authAPI: session.authAPI,
                billingAPI: session.billingAPI,
                workspacesAPI: session.workspacesAPI,
                aiAPI: session.aiAPI,
                headerImages: headerImages
            ),
            onOpenDocument: onOpenDocument
        ) { ClaudeCodeSettingsSection() }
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
            presentationCards: presentationCards,
            presentationEditor: webPresentations as? WebPresentationEditing,
            aiTasks: session.aiTasks,
            presentationAssistant: presentationAssistant,
            localPresentations: session.localPresentations,
            localPresentationsAi: session.localPresentationsAi,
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
            publishing: publishing,
            imageUploader: imageUploader,
            isPremium: session.user?.isPremium ?? false,
            webPresentations: webPresentations,
            writingAgent: writingAgent,
            imageGenerator: writingAgent,
            headerImages: headerImages,
            equations: equations,
            loadActivity: session.contentLoad,
            searchQuery: destination.searchQuery,
            rootTitle: rootTitle ?? String(localized: "Documents")
        ) { link in
            destination.push(.document(id: link.id, title: link.title ?? "Untitled"))
        }
    }
}

// MARK: - Cloud services

/// The services of the cloud, built on each read like the rest of the container, so they always
/// belong to the workspace open now. Nil outside an online workspace: only the backend answers
/// them.
extension AppContainer {
    /// Image uploads; nil outside the open space, where images stay on the device.
    var imageUploader: ImageUploading? {
        session.isOnline ? MediaAPI(client: session.client) : nil
    }

    /// The writing agent of the editor: suggestions while writing, folders for a root document
    /// and pictures drawn by the cloud.
    var writingAgent: WritingAgentAPI? {
        session.onlineWorkspaceId.map { _ in WritingAgentAPI(client: session.client) }
    }

    /// Reading a drawn equation and rendering LaTeX.
    var equations: EquationAPI? {
        session.onlineWorkspaceId.map { _ in EquationAPI(client: session.client) }
    }

    /// The header pictures of the workspace, drawn and kept by the cloud.
    var headerImages: HeaderImagesAPI? {
        session.onlineWorkspaceId.map { HeaderImagesAPI(client: session.client, workspaceId: $0) }
    }

    /// Publishing the documents of the workspace.
    var publishing: DocumentPublishing? {
        session.onlineWorkspaceId.map { PublishingAPI(client: session.client, workspaceId: $0) }
    }

    /// "+ → Presentation" of the documents menu: only in an online workspace.
    var presentationAssistant: PresentationAssistantDependencies? {
        guard let generator = webPresentations as? BriefPresentationGenerating else { return nil }
        return PresentationAssistantDependencies(client: session.client, generator: generator)
    }

    /// The presentations written as web pages; the backend keeps the pages, private until published.
    var webPresentations: WebPresentationPublishing? {
        session.onlineWorkspaceId.map { WebPresentationsAPI(client: session.client, workspaceId: $0) }
    }

    /// The cards of the presentations in the documents menu: a copy in the
    /// workspace's own cache, synced with the backend, so they show offline. Nil unless the
    /// documents are the synced ones of a workspace of the open space.
    var presentationCards: WebPresentationsRepository? {
        guard let synced = session.documents as? SyncedDocumentsRepository, let workspaceId = session.workspace?.id else { return nil }
        return WebPresentationsRepository(store: synced.local, api: webPresentations, workspaceId: workspaceId)
    }
}

// MARK: - Sign-in

extension AppContainer {
    /// The backend services of the sign-in flow.
    func auth() -> AuthDependencies {
        AuthDependencies(
            authAPI: session.authAPI,
            billingAPI: session.billingAPI,
            workspacesAPI: session.workspacesAPI,
            client: session.client,
            preferences: session.preferences,
            // Only one of them: StoreKit is never touched by the build sold outside the App
            // Store, and Stripe never shows in the App Store build.
            appStore: session.salesChannel == .appStore ? session.appStore : nil,
            stripe: session.salesChannel == .stripe ? session.billingAPI : nil,
            appleSignInInBrowser: Self.appleSignInInBrowser
        )
    }

    /// Apple gives no Developer ID provisioning profile to an app with the Sign in with Apple
    /// capability, so the build published outside the App Store signs in with Apple through the
    /// browser (macOS-Direct.entitlements has no `com.apple.developer.applesignin`).
    static var appleSignInInBrowser: Bool {
        #if DIRECT_DISTRIBUTION
        true
        #else
        false
        #endif
    }
}

/// The settings and the sign-in flow read and change the session through `SettingsSession` and
/// `AuthSession`, which list only what each uses; `AppSession` has all of it already.
extension AppSession: SettingsSession, AuthSession {}
