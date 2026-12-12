import Foundation
import Observation
import PresentationsFeature
import WrAI
import WrGenAI
import WriteopiaUI
import WrDocuments
import WritingAgentFeature
import WrModels
import WrPersistenceCore
import WrPresentations

/// Where copied lines go; the system pasteboard in the app, a fake in tests.
public protocol LineClipboard {
    func copy(_ lines: [StoryStep])
}

public enum ExportFormat: String, CaseIterable, Identifiable {
    case json
    case markdown

    public var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .json: "json"
        case .markdown: "md"
        }
    }
}

/// What an AI command reads: the whole document or the step with the cursor.
/// Mirrors `AiTargetMode` of the Compose editor (selected lines aren't available on mobile).
public enum AiTargetMode: String, CaseIterable, Identifiable {
    case document
    case cursor
    /// The lines selected by sliding them. Only offered from the selection menu, like the
    /// Compose app does on mobile.
    case selectedLines

    public var id: String { rawValue }

    /// Targets the user can pick in the AI dialog opened from the regular menu.
    public static let pickable: [AiTargetMode] = [.document, .cursor]

    public var title: String {
        switch self {
        case .document: String(localized: "Document")
        case .cursor: String(localized: "Cursor")
        case .selectedLines: String(localized: "Selected lines")
        }
    }
}

/// Loads a document into the editor and runs the AI commands. Counterpart of
/// `NoteEditorKmpViewModel`: changes are kept in memory and not saved yet.
@Observable
public final class NoteEditorViewModel {
    public let writeopiaManager: WriteopiaStateManager
    public internal(set) var isLoading = false
    public internal(set) var errorMessage: String?
    public internal(set) var hasLoaded = false
    public internal(set) var isAiRunning = false

    // Menu of the editor (Compose `NoteGlobalActionsMenu`).
    public internal(set) var isPublished = false
    public internal(set) var isPublishing = false
    public var publishError: String?
    public var linkError: String?
    public var imageError: String?
    /// Why a drawing could not become an equation, or an equation could not be rendered.
    public var equationError: String?
    /// The equation being edited in the LaTeX dialog; nil while it is closed.
    public var equationEdition: EquationEdition?

    let documentId: String
    let repository: DocumentsRepository
    @ObservationIgnored let aiClient: AiStreaming?
    @ObservationIgnored let publishing: DocumentPublishing?
    @ObservationIgnored let imageUploader: ImageUploading?
    /// Holds while the document opens, so the side menu can show it; nil when nothing shows it.
    @ObservationIgnored let loadActivity: ContentLoadActivity?
    @ObservationIgnored let isPremium: Bool
    @ObservationIgnored let tagAgent: WritingAgentServing?
    /// The backend reading equations in drawings and rendering LaTeX; nil outside an online workspace.
    @ObservationIgnored let equations: EquationServing?
    @ObservationIgnored var equationTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored var aiTask: Task<Void, Never>?
    @ObservationIgnored var suggestionTask: Task<Void, Never>?
    @ObservationIgnored var loadedDocument: WrDocument?

    // Persistence and sync, like `registerForSync` of the Compose editor.
    @ObservationIgnored var syncing: DocumentSyncing? { repository as? DocumentSyncing }
    /// The backend AI that describes link cards; nil in the private space.
    @ObservationIgnored var linkDescribing: LinkCardDescribing? { repository as? LinkCardDescribing }
    @ObservationIgnored var linkCardTasks: [String: Task<Void, Never>] = [:]
    /// Steps as last saved on the device, to find what an edit changed.
    @ObservationIgnored var savedSteps: [String: StoryStep] = [:]
    /// Steps as last sent to the backend.
    @ObservationIgnored var pushedSteps: [String: StoryStep] = [:]
    @ObservationIgnored var lastSyncTimestamp: Int64 = 0
    @ObservationIgnored var changeCountAtLoad = 0
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var pushTask: Task<Void, Never>?
    public internal(set) var isSyncing = false
    /// The presentation button: the cloud AI publishes a deck of the document as a web page; nil
    /// outside an online workspace.
    public private(set) var presentations: PresentationsViewModel?
    /// The writing agent, which suggests actions while the user writes; nil outside an online
    /// workspace, since only the backend answers it. The text it generates comes from the AI the
    /// user picked, like the other AI commands.
    public private(set) var writingAgent: WritingAgentController?
    /// What only the screen can do for the agent (the image picker, the drawing editor).
    @ObservationIgnored public var writingAgentUI: WritingAgentUI?
    /// Set once the document is deleted: nothing is saved or sent anymore.
    public internal(set) var isDeleted = false
    public var deleteError: String?
    public internal(set) var lastSyncFailed = false

    /// Delay after the last edit before sending to the backend. Saving on the device happens on
    /// every edit, like the Compose app.
    public var pushDelay: Duration = .seconds(2)

    // Search inside the document (Compose `showSearch`/`searchInDocument`).
    /// Whether the find bar shows. The matches stay highlighted while it does.
    public internal(set) var isSearchVisible = false
    /// The words the global search found the document by, searched once it is loaded.
    @ObservationIgnored var pendingSearchQuery: String?

    static let fontKey = "wr.editor.font"

    /// `aiClient` and `publishing` are nil in the private space, where there's no backend.
    /// `webPresentations` publishes the presentations of the document; nil hides the feature.
    public init(
        documentId: String,
        repository: DocumentsRepository,
        aiClient: AiStreaming? = nil,
        publishing: DocumentPublishing? = nil,
        imageUploader: ImageUploading? = nil,
        isPremium: Bool = false,
        webPresentations: WebPresentationPublishing? = nil,
        writingAgent: WritingAgentServing? = nil,
        imageGenerator: AiImageGenerating? = nil,
        headerImages: HeaderImageServing? = nil,
        equations: EquationServing? = nil,
        loadActivity: ContentLoadActivity? = nil,
        searchQuery: String? = nil,
        defaults: UserDefaults = .standard,
        writeopiaManager: WriteopiaStateManager = WriteopiaStateManager()
    ) {
        self.documentId = documentId
        self.repository = repository
        self.pendingSearchQuery = searchQuery.flatMap { $0.isEmpty ? nil : $0 }
        self.aiClient = aiClient
        self.publishing = publishing
        self.imageUploader = imageUploader
        self.loadActivity = loadActivity
        self.isPremium = isPremium
        self.tagAgent = writingAgent
        self.equations = equations
        self.defaults = defaults
        self.writeopiaManager = writeopiaManager
        writeopiaManager.onEquationEdit = { [weak self] step in self?.editEquation(stepId: step.id) }
        writeopiaManager.fontFamily = defaults.string(forKey: Self.fontKey).flatMap(EditorFont.init(rawValue:)) ?? .system
        writeopiaManager.customDrawableTypes = [StoryType.drawing.number]
        writeopiaManager.documentCardPreview = { [repository] id in
            guard let document = try? await repository.document(id: id), !document.deleted else { return nil }
            return document.cardPreview()
        }

        if aiClient != nil {
            writeopiaManager.onGenerateSection = { [weak self] stepId in self?.generateSection(stepId: stepId) }
            writeopiaManager.onListStarted = { [weak self] stepId in self?.suggestListItems(after: stepId) }
        }
        writeopiaManager.onLinkCardCreated = { [weak self] card in self?.describeLinkCard(card) }
        if let headerImages {
            writeopiaManager.headerImages = HeaderImagesModel(
                service: headerImages,
                documentTitle: { [weak writeopiaManager] in writeopiaManager?.title ?? "" },
                documentText: { [weak writeopiaManager] in
                    String((writeopiaManager?.documentTextWithTitle ?? "").prefix(WritingActionExecutor.imageContextLimit))
                },
                onApproved: { [weak writeopiaManager] url in writeopiaManager?.setHeaderImage(url) }
            )
        }
        // The cloud AI writes the presentations and the backend publishes them; the backend
        // reads the document it has, so the pending edits go first.
        if let generator = webPresentations as? WebPresentationGenerating {
            self.presentations = PresentationsViewModel(
                documentId: documentId,
                generator: generator,
                beforeGenerate: { [weak self] in await self?.flush() }
            )
        }

        if let writingAgent {
            let executor = WritingActionExecutor(
                manager: writeopiaManager,
                resolveAi: { aiClient },
                resolveImageAi: { imageGenerator },
                createDocument: { [weak self] title in
                    guard let self else { throw CancellationError() }
                    let page = try await self.repository.createDocument(
                        title: title,
                        parentId: self.loadedDocument?.parentId ?? Folder.rootId
                    )
                    return (page.id, page.displayTitle)
                }
            )
            self.writingAgent = WritingAgentController(
                api: writingAgent,
                manager: writeopiaManager,
                executor: executor,
                folders: RepositoryDocumentFolders(
                    documentId: documentId,
                    parentId: { [weak self] in self?.loadedDocument?.parentId ?? Folder.rootId },
                    repository: repository,
                    resolveAi: { aiClient },
                    onMoved: { [weak self] folderId in self?.documentMoved(to: folderId) }
                ),
                // A document without tags is offered some from the workspace catalogue.
                tags: RepositoryDocumentTags(
                    workspaceId: { [weak self] in self?.loadedDocument?.workspaceId ?? "" },
                    tagIds: { [weak self] in self?.tagIds ?? [] },
                    repository: repository,
                    api: writingAgent,
                    onAdded: { [weak self] ids in self?.tagsAdded(ids) }
                ),
                ui: { [weak self] in self?.writingAgentUI ?? NoWritingAgentUI() },
                isEnabled: { [weak self] in self?.isLocked == false }
            )
        }
    }

    public var showsPresentations: Bool { presentations != nil }

    /// Presentations are published on the backend, which takes them from premium accounts only.
    public var presentationsNeedPremium: Bool { presentations != nil && !isPremium }

    /// The document moved to another folder (by the writing agent), so what's saved next keeps
    /// the new folder.
    func documentMoved(to folderId: String) {
        loadedDocument?.parentId = folderId
    }

    // MARK: - Tags (state)

    /// The ids of the tags of the document, from the workspace catalogue. Saved with the document.
    public internal(set) var tagIds: [String] = []
    /// The tag catalogue of the workspace, by name, without the deleted ones.
    public internal(set) var workspaceTags: [DocumentTag] = []

    // MARK: - Menu (state)

    /// Whether the document is a favorite, like "Favorite" in the Compose menu.
    public internal(set) var isFavorite = false
    /// Why the last favorite or move of the menu failed.
    public var menuActionError: String?
    /// True while a favorite is being saved: the toggle waits for it, so two quick taps can't
    /// both start from the same state.
    public internal(set) var isSavingFavorite = false
}

/// The LaTeX of an equation while the user edits it in the dialog.
public struct EquationEdition: Equatable {
    public let stepId: String
    public var latex: String

    public init(stepId: String, latex: String) {
        self.stepId = stepId
        self.latex = latex
    }
}
