import EditorFeature
import PresentationsFeature
import SwiftUI
import WrAI
import WrDocuments
import WrLocalPresentations
import Writeopia
import WriteopiaUI
import WrModels
import WrPersistenceCore
import WrPresentations
import WrUtils

@Observable
final class FolderContentsViewModel {
    private(set) var folders: [Folder] = []
    private(set) var documents: [WrDocument] = []
    /// The presentations Claude Code published into this folder (or favorited, in Favorites).
    private(set) var presentations: [WebPresentation] = []
    private(set) var isLoading = false
    private(set) var isSyncing = false
    private(set) var errorMessage: String?
    /// Last sync failure; the local documents are shown anyway.
    private(set) var syncError: String?
    var actionError: String?

    // Selection by sliding the cards, like the notes list of the Compose app.
    private(set) var selectedIds: Set<String> = []
    private(set) var isSummarizing = false
    var summaryError: String?
    /// The summary in progress, awaited by tests.
    @ObservationIgnored private(set) var summaryTask: Task<Void, Never>?

    /// The folder shown, with its current title and icon; nil for the root.
    private(set) var folder: Folder?
    /// The folders from the root down to the parent of this one, for the breadcrumb.
    private(set) var ancestors: [Folder] = []

    let folderId: String
    /// The tag whose documents are listed, when this "folder" is a tag.
    let tag: DocumentTag?
    let settings: FolderDisplaySettings
    let repository: DocumentsRepository
    /// What opening this folder syncs: the whole workspace, so what changed in any folder (a
    /// document favorited elsewhere, say) arrives here, or just this folder, like before.
    let syncScope: SyncScope
    private let aiClient: AiStreaming?
    /// The AI work running in the background, where the indexes are written.
    private let aiTasks: AiTasks
    /// The local copy of the published presentations; nil outside an online workspace.
    private let cards: WebPresentationsRepository?
    /// The presentations made on this Mac; nil where there is no local AI.
    private let library: LocalPresentations?
    /// Folders of theirs that were deleted: the top level shows what was in them.
    private var missingFolders: Set<String> = []

    init(
        folderId: String,
        folder: Folder? = nil,
        tag: DocumentTag? = nil,
        repository: DocumentsRepository,
        aiClient: AiStreaming? = nil,
        settings: FolderDisplaySettings = FolderDisplaySettings(preferences: nil),
        syncScope: SyncScope = .workspace,
        presentations: WebPresentationsRepository? = nil,
        localPresentations: LocalPresentations? = nil,
        aiTasks: AiTasks = AiTasks()
    ) {
        self.cards = presentations
        self.library = localPresentations
        self.aiTasks = aiTasks
        self.folderId = folderId
        // The folder that was opened, so its menu works before the stored copy is read.
        self.folder = folder?.id == folderId ? folder : nil
        self.tag = tag
        self.repository = repository
        self.aiClient = aiClient
        self.settings = settings
        self.syncScope = syncScope
    }

    /// The "folder" that lists every favorite of the workspace.
    static let favoritesId = "wr.favorites"

    /// The "folder" that lists the documents carrying a tag.
    static func tagFolderId(_ tagId: String) -> String { "wr.tag:\(tagId)" }

    var isRoot: Bool { folderId == Folder.rootId }
    var isFavorites: Bool { folderId == Self.favoritesId }
    var isTag: Bool { tag != nil }
    /// Items can be created and dropped only in a real folder.
    var canCreateItems: Bool { !isFavorites && !isTag }
    /// Documents of the open space sync with the backend, so the cards tell which ones still
    /// have to be sent. A private space never syncs, so nothing is marked there.
    var showsSyncState: Bool { repository is DocumentSyncing }

    var hasSelection: Bool { !selectedIds.isEmpty }
    var canSummarize: Bool { aiClient != nil }
    /// Folders and published presentations can be selected, but not duplicated nor summarized:
    /// with one in the selection, only favorite, move and delete are offered, like the Compose app.
    var selectionHasFolders: Bool {
        folders.contains { selectedIds.contains($0.id) } || presentations.contains { selectedIds.contains($0.id) }
            || !selectedIds.isDisjoint(with: localPresentationIds)
    }

    private var presentationIds: Set<String> { Set(presentations.map(\.id)) }

    /// The presentations made on this Mac that this screen shows.
    var localPresentations: [LocalPresentation] {
        guard let library, !isTag else { return [] }
        if isFavorites { return library.presentations.filter(\.isFavorite) }
        return library.presentations(inFolder: folderId, missing: missingFolders)
    }

    private var localPresentationIds: Set<String> { Set(localPresentations.map(\.id)) }

    func select(_ id: String, _ selected: Bool) {
        if selected {
            selectedIds.insert(id)
        } else {
            selectedIds.remove(id)
        }
    }

    func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    func isSelected(_ id: String) -> Bool { selectedIds.contains(id) }

    func clearSelection() {
        selectedIds.removeAll()
    }

    /// Whether every selected item is a favorite, so the button removes them from the favorites.
    var selectionIsFavorite: Bool {
        let selected = items.filter { selectedIds.contains($0.id) }
        return !selected.isEmpty && selected.allSatisfy(\.isFavorite)
    }

    /// Copies the selected documents and folders, like "Copy" of the Compose selection menu.
    func copySelected() async {
        let ids = Array(selectedIds.subtracting(presentationIds).subtracting(localPresentationIds))
        clearSelection()
        await perform { try await self.repository.duplicate(ids: ids) }
    }

    /// Favorites the selection, or removes it from the favorites when it's all favorites already.
    func favoriteSelected() async {
        let published = selectedIds.intersection(presentationIds)
        let local = selectedIds.intersection(localPresentationIds)
        let ids = Array(selectedIds.subtracting(published).subtracting(local))
        let favorite = !selectionIsFavorite
        library?.setFavorite(favorite, local)
        clearSelection()
        if !published.isEmpty, let cards {
            // Kept here first, sent with the presentations' sync (later, when offline).
            cards.setFavorite(ids: Array(published), favorite: favorite)
            await loadLocal()
            await cards.sync()
        }
        if !ids.isEmpty {
            await perform { try await self.repository.setFavorite(ids: ids, favorite: favorite) }
        }
        await loadLocal()
    }

    /// The selected folders, which the picker mustn't offer as a destination.
    var selectedFolderIds: Set<String> {
        Set(folders.map(\.id)).intersection(selectedIds)
    }

    /// Moves every selected folder and document into `folderId`, like dragging the selection
    /// onto a folder in the Compose app. Each move bumps the item's timestamp, so the next sync
    /// sends it to the backend when it couldn't be sent right away.
    func moveSelected(to folderId: String) async {
        let local = selectedIds.intersection(localPresentationIds)
        library?.move(local, to: folderId)
        let ids = selectedIds.subtracting([folderId]).subtracting(local)
        clearSelection()
        guard !ids.isEmpty else { return }

        let movingFolders = Set(folders.map(\.id)).intersection(ids)
        let movingPresentations = presentationIds.intersection(ids)
        folders.removeAll { ids.contains($0.id) }
        documents.removeAll { ids.contains($0.id) }
        presentations.removeAll { ids.contains($0.id) }

        if !movingPresentations.isEmpty, let cards {
            cards.move(ids: Array(movingPresentations), to: folderId)
            await cards.sync()
        }

        var failure: String?
        for id in ids.subtracting(movingPresentations) {
            do {
                if movingFolders.contains(id) {
                    try await repository.moveFolder(id: id, toFolder: folderId)
                } else {
                    try await repository.moveDocument(id: id, toFolder: folderId)
                }
            } catch {
                failure = failure ?? error.userMessage
            }
        }
        if let failure {
            actionError = failure
        }
        await load()
    }

    /// Deletes the selection (folders with everything inside).
    func deleteSelected() async {
        let published = selectedIds.intersection(presentationIds)
        let local = selectedIds.intersection(localPresentationIds)
        let ids = selectedIds.subtracting(published).subtracting(local)
        clearSelection()
        folders.removeAll { ids.contains($0.id) }
        documents.removeAll { ids.contains($0.id) }
        deleteLocalPresentations(ids: local)
        if !published.isEmpty {
            await deletePresentations(ids: Array(published))
        }
        if !ids.isEmpty {
            await perform { try await self.repository.deleteItems(ids: Array(ids)) }
        }
    }

    /// Where to open the presentation; nil when it failed, with the reason in `actionError`.
    func link(for presentation: WebPresentation) async -> URL? {
        guard let cards else { return URL(string: presentation.url) }
        do {
            return URL(string: try await cards.link(for: presentation))
        } catch {
            actionError = error.localizedDescription
            return nil
        }
    }

    /// Where to open a presentation made on this Mac; nil when it failed, with the reason in `actionError`.
    func link(for presentation: LocalPresentation) async -> URL? {
        #if os(macOS)
        do {
            return try await library?.url(for: presentation.id)
        } catch {
            actionError = error.localizedDescription
        }
        #endif
        return nil
    }

    func deleteLocalPresentations(ids: Set<String>) {
        for id in ids {
            do { try library?.delete(id) } catch { actionError = error.localizedDescription }
        }
    }

    /// Asks where to save the presentation as one HTML file.
    func exportLocalPresentation(_ presentation: LocalPresentation) {
        #if os(macOS)
        do { try library?.exportAskingWhere(presentation) } catch { actionError = error.localizedDescription }
        #endif
    }

    /// What the share sheet of the presentation shows; nil outside an online workspace.
    func sharing(_ presentation: WebPresentation) -> ShareViewModel? {
        cards?.sharing.map { ShareViewModel(presentation: presentation, api: $0) }
    }

    /// Deletes the presentations: public links stop working. Needs the network.
    func deletePresentations(ids: [String]) async {
        guard let cards else { return }
        do {
            try await cards.delete(ids: ids)
        } catch {
            actionError = error.localizedDescription
        }
        await loadLocal()
    }

    /// Dropped image files become one note each in this folder, an untitled document with the
    /// image as its only step, like `importImages` of the Compose notes menu.
    func importImages(_ urls: [URL]) async {
        let images = urls.filter { ImageProcessing.supportedExtensions.contains($0.pathExtension.lowercased()) }
        guard canCreateItems, !images.isEmpty else { return }

        for url in images {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let jpeg = ImageProcessing.jpeg(from: data),
                  let file = try? ImageFiles.save(jpeg)
            else {
                actionError = String(localized: "\(url.lastPathComponent) can't be added as an image.")
                continue
            }

            await perform {
                var document = try await self.repository.createDocument(title: "", parentId: self.folderId)
                document.content.append(StoryStep(type: .image, path: file.path(percentEncoded: false), position: Rank.at(1)))
                try await self.repository.save(document)
            }
        }
        await load()
    }

    /// Summarizes the selected documents with the AI into a new document of this folder, like
    /// "AI Summary" of the Compose selection menu. Runs with Apple Intelligence on the device, or
    /// the cloud AI (see `AppSession.aiClient`).
    func summarizeSelected() {
        guard let aiClient, hasSelection else { return }
        let ids = documents.map(\.id).filter { selectedIds.contains($0) }
        clearSelection()
        guard !ids.isEmpty else {
            summaryError = String(localized: "Select at least one document to summarize.")
            return
        }

        summaryTask?.cancel()
        isSummarizing = true
        summaryTask = Task { await summarize(ids: ids, with: aiClient) }
    }

    /// Stops the summary in progress; nothing is saved.
    func cancelSummary() {
        summaryTask?.cancel()
        summaryTask = nil
    }

    private func summarize(ids: [String], with aiClient: AiStreaming) async {
        defer {
            isSummarizing = false
            summaryTask = nil
        }

        do {
            var prompt = ""
            for id in ids {
                let document = try await repository.document(id: id)
                prompt += "====================================================\n"
                prompt += DocumentToMarkdown.parse(document.content)
                prompt += "====================================================\n\n"
            }

            var answer = ""
            for try await partial in aiClient.stream(.summary, prompt: prompt) {
                answer = partial
            }
            // A cancelled stream just ends: don't mistake it for an empty answer.
            try Task.checkCancellation()

            guard let summary = MarkdownToDocument.read(answer, parentId: folderId, workspaceId: "") else {
                summaryError = String(localized: "The AI didn't return a summary.")
                return
            }
            try Task.checkCancellation()
            try await repository.save(summary)
            await load()
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            summaryError = error.userMessage
        }
    }

    // MARK: - Index

    /// Writes an index of the selected documents: a new document with a card for each one, like
    /// "Index" of the AI options of the Compose selection menu. It's written in this folder, or at
    /// the root when this is the favorites or a tag. Runs as one of the `AiTasks`.
    func indexSelected() {
        let ids = documents.map(\.id).filter { selectedIds.contains($0) }
        clearSelection()
        guard !ids.isEmpty else {
            actionError = String(localized: "Select at least one document to index.")
            return
        }

        let parentId = canCreateItems ? folderId : Folder.rootId
        let indexer = DocumentsIndexer(repository: repository, aiClient: aiClient)
        let description = ids.count == 1
            ? String(localized: "Indexing 1 document")
            : String(localized: "Indexing \(ids.count) documents")
        enqueueIndex(description: description, into: parentId) {
            try await indexer.indexDocuments(ids, into: parentId)
        }
    }

    /// Writes an index of the documents right inside `folder`, in that folder. Nil indexes the
    /// folder shown.
    func indexFolder(_ folder: Folder? = nil) {
        guard let target = folder ?? self.folder else { return }
        let indexer = DocumentsIndexer(repository: repository, aiClient: aiClient)
        let title = target.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = title.isEmpty
            ? String(localized: "Indexing the folder")
            : String(localized: "Indexing \"\(title)\"")
        enqueueIndex(description: description, into: target.id) {
            try await indexer.indexFolder(target.id, folderTitle: title)
        }
    }

    /// The id prefix of the index tasks, so tests can wait for them.
    static let indexTaskPrefix = "documents.index."

    private func enqueueIndex(description: String, into parentId: String, write: @escaping () async throws -> WrDocument) {
        aiTasks.enqueue(id: Self.indexTaskPrefix + UUID().uuidString, description: description) { [weak self] in
            do {
                _ = try await write()
                // The index shows right away when it was written in the folder shown.
                if let self, parentId == self.folderId {
                    await self.loadLocal()
                }
                return nil
            } catch let error as DocumentsIndexer.IndexError {
                return error.userMessage
            } catch is CancellationError {
                return nil
            } catch {
                return error.userMessage
            }
        }
    }

    var isEmpty: Bool { folders.isEmpty && documents.isEmpty && presentations.isEmpty && localPresentations.isEmpty }

    /// Folders, documents and published presentations shown together, sorted as one list in the
    /// order chosen in the menu.
    var items: [FolderItem] {
        let local = localPresentations.map { presentation in
            FolderItem.localPresentation(presentation, isBeingWritten: library?.isWorking(on: presentation.id) ?? false)
        }
        return (folders.map(FolderItem.folder) + documents.map(FolderItem.document) + presentations.map(FolderItem.presentation) + local)
            .sorted(by: settings.order)
    }

    /// The load in progress, so the appearance of the view and the return from a document
    /// don't sync the folder twice.
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// Shows what's on this device right away, then syncs the folder with the backend (open
    /// space) and shows the result, like the notes list of the Compose app.
    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        let task = Task { await performLoad() }
        loadTask = task
        defer { loadTask = nil }
        await task.value
    }

    private func performLoad() async {
        isLoading = true
        defer { isLoading = false }

        await loadLocal()

        // The published presentations are a backend resource of their own: they sync whether or
        // not the documents can.
        await refreshPresentations()

        guard let syncing = repository as? DocumentSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            // Favorites and tags gather documents from every folder: the whole workspace syncs
            // whatever the scope.
            if isFavorites || isTag || syncScope == .workspace {
                try await syncing.syncWorkspaceChanges()
            } else {
                try await syncing.syncFolder(folderId)
            }
            syncError = nil
            await loadLocal()
        } catch is CancellationError {
            return
        } catch {
            // Offline or the backend failed: what's on the device is still shown.
            syncError = error.userMessage
        }
    }

    func loadLocal() async {
        do {
            let contents: FolderContents
            if let tag {
                contents = FolderContents(documents: try await repository.documents(withTag: tag.id))
            } else if isFavorites {
                contents = try await repository.favorites()
            } else {
                contents = try await repository.folderContents(folderId: folderId)
            }
            folders = contents.folders
            documents = contents.documents
            presentations = await shownPresentations()
            await findMissingFolders()
            if !isRoot, !isFavorites, !isTag {
                setPath(try await repository.folderPath(to: folderId))
            }
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.userMessage
        }
    }

    /// Reads the presentations again from the backend and shows them, e.g. after this app changed one.
    func refreshPresentations() async {
        guard let cards else { return }
        await cards.sync()
        presentations = await shownPresentations()
    }

    /// The published presentations this screen shows, from the local copy.
    private func shownPresentations() async -> [WebPresentation] {
        guard let cards, !isTag else { return [] }
        let all = cards.presentations()
        if isFavorites { return all.filter(\.favorite) }
        let repository = repository
        return await FolderPresentations.of(folderId: folderId, in: all) { id in
            guard let folder = try? await repository.folder(id: id) else { return false }
            return !folder.deleted
        }
    }

    private func findMissingFolders() async {
        guard isRoot, let library else { return }
        let repository = repository
        missingFolders = await library.missingFolders { id in
            guard let folder = try? await repository.folder(id: id) else { return false }
            return !folder.deleted
        }
    }

    /// Creates a folder here with `icon`, picked in the same sheet that edits folders.
    func createFolder(title: String, icon: IconInfo? = nil) async {
        let created: Folder
        do {
            created = try await repository.createFolder(title: normalized(title, fallback: "New folder"), parentId: folderId)
        } catch {
            actionError = error.userMessage
            return
        }
        // The folder exists now: a failed icon doesn't make it look like the creation failed.
        if let icon {
            var withIcon = created
            withIcon.icon = icon
            if (try? await repository.updateFolder(withIcon)) == nil {
                actionError = String(localized: "The folder was created, but its icon couldn't be saved.")
            }
        }
        await load()
    }

    /// A new, untitled document in this folder. The title is typed in the editor, like the
    /// Compose app does, so there is nothing to ask before opening it.
    func createDocument() async -> WrDocument? {
        var created: WrDocument?
        await perform {
            created = try await self.repository.createDocument(title: "", parentId: self.folderId)
        }
        return created
    }

    /// An item dropped into a folder, kept while the move can be undone, like the snackbar of the
    /// Compose app.
    struct DroppedMove: Identifiable, Equatable {
        let id = UUID()
        let item: FolderItem.Payload
        let itemTitle: String
        let folderTitle: String
        /// The folder the item was in before the drop.
        let previousParentId: String
    }

    /// The last drop into a folder, while it can still be undone.
    private(set) var lastDrop: DroppedMove?

    /// Moves the dragged item into `folder`. The item leaves the grid right away and the folder
    /// is reloaded afterwards, so its item count reflects the move.
    func move(_ payload: String, into folder: Folder) async -> Bool {
        guard let dragged = FolderItem.Payload(payload), dragged.id != folder.id else { return false }

        // Read before the move, for its undo. An item dragged from another window isn't listed
        // here, so it's read from the repository.
        let source = await dropSource(of: dragged)

        let previousFolders = folders
        let previousDocuments = documents
        switch dragged.kind {
        case .folder: folders.removeAll { $0.id == dragged.id }
        case .document: documents.removeAll { $0.id == dragged.id }
        case .presentation: presentations.removeAll { $0.id == dragged.id }
        case .localPresentation: break
        }

        do {
            switch dragged.kind {
            case .folder: try await repository.moveFolder(id: dragged.id, toFolder: folder.id)
            case .document: try await repository.moveDocument(id: dragged.id, toFolder: folder.id)
            case .presentation: await movePresentation(dragged.id, to: folder.id)
            case .localPresentation: library?.move([dragged.id], to: folder.id)
            }
            if let source {
                lastDrop = DroppedMove(
                    item: dragged,
                    itemTitle: source.title,
                    folderTitle: folder.displayTitle,
                    // A document without a parent is at the root.
                    previousParentId: source.parentId ?? Folder.rootId
                )
            }
            await load()
            return true
        } catch let error as MoveError {
            folders = previousFolders
            documents = previousDocuments
            actionError = error.userMessage
        } catch {
            folders = previousFolders
            documents = previousDocuments
            actionError = error.userMessage
        }
        return false
    }

    /// The title and folder of a dragged item, from this folder's list or else the repository.
    private func dropSource(of dragged: FolderItem.Payload) async -> (title: String, parentId: String?)? {
        switch dragged.kind {
        case .folder:
            let found = folders.first { $0.id == dragged.id }
            let folder: Folder? = if let found { found } else { try? await repository.folder(id: dragged.id) }
            return folder.map { ($0.displayTitle, $0.parentId) }
        case .document:
            let found = documents.first { $0.id == dragged.id }
            let document: WrDocument? = if let found { found } else { try? await repository.document(id: dragged.id) }
            return document.map { ($0.displayTitle, $0.parentId) }
        case .presentation:
            let found = presentations.first { $0.id == dragged.id }
                ?? cards?.presentations().first { $0.id == dragged.id }
            return found.map { ($0.title, $0.folderId) }
        case .localPresentation:
            return library?[dragged.id].map { ($0.title, $0.folderId) }
        }
    }

    /// Moves a published presentation here first, then sends it (later, when offline).
    private func movePresentation(_ id: String, to folderId: String) async {
        guard let cards else { return }
        cards.move(ids: [id], to: folderId)
        await cards.sync()
    }

    /// The drop being undone, so a second tap doesn't move it again.
    @ObservationIgnored private var undoingDropId: UUID?

    /// Puts the item of `drop` back in the folder it was in. Only the current drop is undone;
    /// when the move fails, its banner stays so it can be tried again.
    func undo(_ drop: DroppedMove) async {
        guard lastDrop == drop, undoingDropId != drop.id else { return }
        undoingDropId = drop.id
        defer { undoingDropId = nil }

        do {
            switch drop.item.kind {
            case .folder: try await repository.moveFolder(id: drop.item.id, toFolder: drop.previousParentId)
            case .document: try await repository.moveDocument(id: drop.item.id, toFolder: drop.previousParentId)
            case .presentation: await movePresentation(drop.item.id, to: drop.previousParentId)
            case .localPresentation: library?.move([drop.item.id], to: drop.previousParentId)
            }
            dismiss(drop)
        } catch {
            actionError = error.userMessage
        }
        await load()
    }

    /// Forgets `drop` once it can no longer be undone. A newer drop is kept.
    func dismiss(_ drop: DroppedMove) {
        if lastDrop == drop { lastDrop = nil }
    }

    // MARK: - Edition menu of the folder

    /// Renames the folder and changes its icon. An empty name keeps the current one.
    /// Returns whether the change was saved.
    @discardableResult
    func updateFolder(title: String, icon: IconInfo?) async -> Bool {
        guard var edited = folder else { return false }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { edited.title = trimmed }
        edited.icon = icon

        let previous = folder
        folder = edited
        do {
            folder = try await repository.updateFolder(edited)
            return true
        } catch {
            folder = previous
            actionError = error.userMessage
            return false
        }
    }

    /// Changes the icon of this folder, picked on its title. The name stays.
    @discardableResult
    func changeIcon(_ icon: IconInfo?) async -> Bool {
        await updateFolder(title: "", icon: icon)
    }

    /// Renames a folder of the list and changes its icon, from its card: the icon picker on the
    /// icon and the edition sheet behind its "more" button (or, on the Mac, its context menu),
    /// like the icon and the edition dialog of a folder card in the Compose app. A nil or empty name keeps the current one.
    /// Returns whether the change was saved.
    @discardableResult
    func updateFolder(id: String, title: String? = nil, icon: IconInfo?) async -> Bool {
        if id == folderId { return await updateFolder(title: title ?? "", icon: icon) }
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return false }
        var edited = folders[index]
        if let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            edited.title = trimmed
        }
        edited.icon = icon

        let previous = folders[index]
        folders[index] = edited
        do {
            let saved = try await repository.updateFolder(edited)
            if let current = folders.firstIndex(where: { $0.id == id }) { folders[current] = saved }
            return true
        } catch {
            if let current = folders.firstIndex(where: { $0.id == id }) { folders[current] = previous }
            actionError = error.userMessage
            return false
        }
    }

    /// Moves this folder into `targetId`. Returns the folders from the root down to this one in
    /// its new place, to rebuild the navigation, or nil when it couldn't be moved.
    func moveFolder(to targetId: String) async -> [Folder]? {
        guard let folder, targetId != folder.parentId else { return nil }
        do {
            try await repository.moveFolder(id: folder.id, toFolder: targetId)
            let path = try await repository.folderPath(to: folder.id)
            setPath(path)
            return path
        } catch let error as MoveError {
            actionError = error.userMessage
        } catch {
            actionError = error.userMessage
        }
        return nil
    }

    /// Deletes this folder with everything inside it. Returns whether it was deleted.
    func deleteFolder() async -> Bool {
        guard !isRoot, !isFavorites else { return false }
        do {
            try await repository.deleteItems(ids: [folderId])
            return true
        } catch {
            actionError = error.userMessage
            return false
        }
    }

    private func setPath(_ path: [Folder]) {
        guard let current = path.last, current.id == folderId else { return }
        folder = current
        ancestors = Array(path.dropLast())
    }

    private func perform(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            await load()
        } catch {
            actionError = error.userMessage
        }
    }

    private func normalized(_ title: String, fallback: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
