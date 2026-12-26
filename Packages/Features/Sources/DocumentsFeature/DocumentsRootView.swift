import PresentationAssistantFeature
import SwiftUI
import WrAI
import WrLocalPresentations
import WrModels
import WrNavigation
import WrPersistenceCore
import WrPresentations
import WrStorage

/// What the Documents tab needs from the app, built by `AppContainer.documents()` for the open
/// space and workspace. The editor and the graph are other features: the app builds their screens.
public struct DocumentsDependencies<DocumentScreen: View, GraphScreen: View> {
    /// With `documentsVersion`, which tree is shown: a different workspace, or the documents
    /// reloaded, start again from the root.
    public let workspaceId: String?
    public let documentsVersion: Int
    /// The title of the root folder; nil shows "Documents".
    public let workspaceName: String?
    public let preferences: Preferences
    public let documents: DocumentsRepository
    public let aiClient: AiStreaming?
    public let presentationCards: WebPresentationsRepository?
    public let presentationEditor: WebPresentationEditing?
    public let aiTasks: AiTasks
    /// The "+ → Presentation" assistant; nil outside an online workspace.
    public let presentationAssistant: PresentationAssistantDependencies?
    /// The presentations made on this Mac, and the model that makes them (nil until one is set up).
    public let localPresentations: LocalPresentations?
    public let localPresentationsAi: (any StructuredGenerating)?
    /// The editor of a document; `rootTitle` names the root folder in it.
    public let documentScreen: (_ destination: DocumentDestination, _ rootTitle: String) -> DocumentScreen
    /// The graph of the workspace, opening what is picked in the router.
    public let graphScreen: (DocumentsRouter) -> GraphScreen

    public init(
        workspaceId: String?,
        documentsVersion: Int,
        workspaceName: String?,
        preferences: Preferences,
        documents: DocumentsRepository,
        aiClient: AiStreaming?,
        presentationCards: WebPresentationsRepository?,
        presentationEditor: WebPresentationEditing?,
        aiTasks: AiTasks,
        presentationAssistant: PresentationAssistantDependencies? = nil,
        localPresentations: LocalPresentations? = nil,
        localPresentationsAi: (any StructuredGenerating)? = nil,
        documentScreen: @escaping (_ destination: DocumentDestination, _ rootTitle: String) -> DocumentScreen,
        graphScreen: @escaping (DocumentsRouter) -> GraphScreen
    ) {
        self.workspaceId = workspaceId
        self.documentsVersion = documentsVersion
        self.workspaceName = workspaceName
        self.preferences = preferences
        self.documents = documents
        self.aiClient = aiClient
        self.presentationCards = presentationCards
        self.presentationEditor = presentationEditor
        self.aiTasks = aiTasks
        self.presentationAssistant = presentationAssistant
        self.localPresentations = localPresentations
        self.localPresentationsAi = localPresentationsAi
        self.documentScreen = documentScreen
        self.graphScreen = graphScreen
    }
}

/// Documents tab: the folders and documents of the current workspace.
public struct DocumentsRootView<DocumentScreen: View, GraphScreen: View>: View {
    private let router: DocumentsRouter
    private let dependencies: DocumentsDependencies<DocumentScreen, GraphScreen>

    /// `router` is shared with the side menu of landscape, which navigates this tab too.
    public init(router: DocumentsRouter = DocumentsRouter(), dependencies: DocumentsDependencies<DocumentScreen, GraphScreen>) {
        self.router = router
        self.dependencies = dependencies
    }

    public var body: some View {
        DocumentsNavigation(dependencies: dependencies, router: router)
            // A different workspace means a different tree: start again from its root.
            .id("\(dependencies.workspaceId ?? "")-\(dependencies.documentsVersion)")
            .onChange(of: dependencies.workspaceId) { router.reset() }
            // An icon picked in the editor shows on the cards and in the side menu too.
            .onReceive(NotificationCenter.default.publisher(for: .documentIconChanged)) { _ in
                router.contentsChanged()
            }
    }
}

private struct DocumentsNavigation<DocumentScreen: View, GraphScreen: View>: View {
    let dependencies: DocumentsDependencies<DocumentScreen, GraphScreen>
    @Bindable var router: DocumentsRouter
    @State private var settings: FolderDisplaySettings

    /// Ties a document card to the editor pushed from it, so the card zooms into the editor,
    /// like the shared element transition of the Compose app.
    @Namespace private var zoomNamespace

    init(dependencies: DocumentsDependencies<DocumentScreen, GraphScreen>, router: DocumentsRouter) {
        self.dependencies = dependencies
        self.router = router
        _settings = State(initialValue: FolderDisplaySettings(preferences: dependencies.preferences))
    }

    var body: some View {
        let rootTitle = dependencies.workspaceName ?? String(localized: "Documents")
        NavigationStack(path: $router.path) {
            folderView(id: Folder.rootId, title: rootTitle, rootTitle: rootTitle)
                .navigationDestination(for: DocumentsRoute.self) { route in
                    switch route {
                    case .folder(let folder):
                        folderView(id: folder.id, folder: folder, title: folder.displayTitle, rootTitle: rootTitle)
                    case .favorites:
                        folderView(id: FolderContentsViewModel.favoritesId, title: String(localized: "Favorites"), rootTitle: rootTitle)
                    case .tag(let tag):
                        folderView(id: FolderContentsViewModel.tagFolderId(tag.id), tag: tag, title: tag.name, rootTitle: rootTitle)
                    case .graph:
                        dependencies.graphScreen(router)
                    case .document(let id, let title, let searchQuery):
                        let destination = DocumentDestination(id: id, title: title, searchQuery: searchQuery) { route in
                            router.path.append(route)
                        }
                        dependencies.documentScreen(destination, rootTitle)
                            .zoomTransition(sourceID: id, in: zoomNamespace)
                    }
                }
        }
    }

    private func folderView(id: String, folder: Folder? = nil, tag: DocumentTag? = nil, title: String, rootTitle: String) -> some View {
        let isFolder = tag == nil && id != FolderContentsViewModel.favoritesId
        return FolderContentsView(
            folderId: id,
            folder: folder,
            tag: tag,
            title: title,
            rootTitle: rootTitle,
            repository: dependencies.documents,
            aiClient: dependencies.aiClient,
            settings: settings,
            path: $router.path,
            contentsVersion: router.contentsVersion,
            onItemsChange: router.treeChanged,
            transitionNamespace: zoomNamespace,
            presentations: dependencies.presentationCards,
            presentationEditor: dependencies.presentationEditor,
            aiTasks: dependencies.aiTasks,
            presentationAssistant: dependencies.presentationAssistant,
            localPresentations: dependencies.localPresentations,
            localPresentationsAi: dependencies.localPresentationsAi
        )
        // Shown again when the person comes back to it: the last one shown is the one open.
        .onAppear { router.folderShown(id, isFolder: isFolder) }
        // The side menu replaces the path (`open(folder:)`), so a folder can take the place of
        // another at the same depth of the stack. Without its own identity the macOS stack
        // keeps the screen that was there: its view model is never loaded for the new folder
        // and it reads "This folder is empty".
        .id(id)
    }
}
