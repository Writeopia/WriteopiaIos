import Foundation
import WrModels
import WrPersistence
import WrPersistenceCore

// MARK: - Synced repository

/// Documents that also live on the backend and can be synced.
public protocol DocumentSyncing: AnyObject {
    /// Brings the folder in sync with the backend, like `FolderSync` of the Compose app.
    func syncFolder(_ folderId: String) async throws
    /// Brings the whole workspace in sync with the backend, like `WorkspaceSync` of the
    /// Compose app: what changed anywhere comes, so the pages that gather documents from every
    /// folder (favorites, tags) are complete, and a document favorited elsewhere shows up even
    /// when its folder was never opened here.
    func syncWorkspaceChanges() async throws
    /// The same, telling `progress` how many of the documents received are merged so far.
    func syncWorkspaceChanges(progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws
    /// Merges the backend copy into the local one and returns the result when it changed, like
    /// `DocumentLoadUseCase.fetchAndMergeFromBackend`.
    func fetchAndMerge(documentId: String) async throws -> WrDocument?
    /// Sends the steps changed while editing and records the sync time on the document.
    func pushSteps(
        document: WrDocument,
        changes: [StoryStep],
        deletions: [String],
        lastSyncTimestamp: Int64
    ) async throws -> Int64
}

public extension DocumentSyncing {
    /// Syncs without telling the progress, for syncs that can't count it.
    func syncWorkspaceChanges(progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws {
        try await syncWorkspaceChanges()
    }
}

/// Documents whose link cards the backend AI can describe.
public protocol LinkCardDescribing: AnyObject {
    /// Has the backend describe the page of `step`, a link card of the document, and save the
    /// description in the card; then syncs the document from the time of the request on and
    /// returns the card as the backend has it, with the description as its text.
    func describeLinkCard(documentId: String, step: StoryStep) async throws -> StoryStep
}

/// The open space: everything is read from and written to the local cache first, then synced
/// with the backend.
public final class SyncedDocumentsRepository: DocumentsRepository, DocumentSyncing, StepStore, LinkCardDescribing {
    public let local: LocalDocumentsRepository
    private let remote: RemoteDocumentsRepository
    private let api: SyncAPI
    private var lastFolderSync: [String: Date] = [:]
    /// The workspace sync in progress, joined by whoever asks for one meanwhile.
    private var workspaceSyncTask: Task<Void, Error>?

    private let stepSync: DocumentStepSync

    public init(local: LocalDocumentsRepository, remote: RemoteDocumentsRepository, api: SyncAPI) {
        self.local = local
        self.remote = remote
        self.api = api
        self.stepSync = DocumentStepSync(local: local, api: api)
    }

    public var workspaceId: String { remote.workspaceId }

    // MARK: - Tags: the catalogue lives on this device and goes up with the folder sync.

    public func tags() async throws -> [DocumentTag] {
        try local.storedTags()
    }

    public func documents(withTag tagId: String) async throws -> [WrDocument] {
        try await local.documents(withTag: tagId)
    }

    public func allContents() async throws -> FolderContents {
        try await local.allContents()
    }

    /// Stores the tag and sends it right away; when that fails the next folder sync sends it.
    public func saveTag(_ tag: DocumentTag) async throws {
        var tag = tag
        tag.workspaceId = workspaceId
        try local.storeTag(tag)
        do {
            try await api.sendTags([tag])
            try markSynced(tag)
        } catch {
            // The tag stays outdated and goes with the next sync.
        }
    }

    private func markSynced(_ sent: DocumentTag) throws {
        guard var stored = try local.storedTag(id: sent.id), stored.lastUpdatedAt <= sent.lastUpdatedAt else { return }
        stored.lastSyncedAt = max(Date.nowMillis, stored.lastUpdatedAt)
        try local.storeTag(stored)
    }

    public func folderContents(folderId: String) async throws -> FolderContents {
        try await local.folderContents(folderId: folderId)
    }

    public func favorites() async throws -> FolderContents {
        try await local.favorites()
    }

    public func document(id: String) async throws -> WrDocument {
        if let document = try? await local.document(id: id) {
            return document
        }
        // Not synced to this device yet.
        let document = try await remote.document(id: id)
        var synced = document
        synced.lastSyncedAt = document.lastUpdatedAt
        try local.store(synced)
        return synced
    }

    public func search(query: String) async throws -> [WrDocument] {
        try await searchAll(query: query).documents
    }

    /// Searches here and on the backend at once and merges what both find, like the Compose
    /// app: the documents on this device first (the ones not synced yet are only here), then the
    /// backend's additions, the copy with the words inside it winning (`SearchResults.merged`).
    /// The presentations of the local AI, never synced, come from this device. When one side
    /// fails, the other answers alone; the error surfaces only when both fail.
    public func searchAll(query: String) async throws -> SearchResults {
        async let remoteSearch = Self.outcome { [remote] in try await remote.searchAll(query: query) }
        // On the main actor: the local repository's `searchAll` is the default of its
        // `DocumentsRepository` conformance, which is main-actor isolated, and `async let`
        // runs its work off the main actor.
        async let localSearch = Self.outcome { @MainActor [local] in try await local.searchAll(query: query) }
        let (fromBackend, onDevice) = await (remoteSearch, localSearch)

        switch (onDevice, fromBackend) {
        case (.success(let here), .success(let there)):
            return SearchResults.merged(here, there, query: query)
        case (.success(let here), .failure):
            return here
        case (.failure, .success(let there)):
            return there
        case (.failure(let error), .failure):
            throw error
        }
    }

    /// What `body` gives, or the error it throws. (The async `Result(catching:)` of newer
    /// toolchains, which the CI compiler doesn't have.)
    private static func outcome<T>(_ body: () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await body())
        } catch {
            return .failure(error)
        }
    }

    /// Folders are created here with their final id and sent right away; when that fails the next
    /// sync of their parent sends them.
    public func createFolder(title: String, parentId: String) async throws -> Folder {
        var folder = try await local.createFolder(title: title, parentId: parentId)
        if (try? await api.sendFolders([folder])) != nil {
            folder.lastSyncedAt = Date()
            try local.store(folder)
        }
        return folder
    }

    public func createDocument(title: String, parentId: String) async throws -> WrDocument {
        var document = try await local.createDocument(title: title, parentId: parentId)
        document.workspaceId = workspaceId
        try local.store(document)
        try? await sendAndMarkSynced([document])
        return try local.storedDocument(id: document.id) ?? document
    }

    public func moveDocument(id: String, toFolder folderId: String) async throws {
        try await local.moveDocument(id: id, toFolder: folderId)
        // When the backend can't be reached, the next sync of the folder sends the new parent.
        if (try? await remote.moveDocument(id: id, toFolder: folderId)) != nil,
           var document = try local.storedDocument(id: id) {
            document.lastSyncedAt = document.lastUpdatedAt
            try local.store(document)
        }
    }

    public func moveFolder(id: String, toFolder folderId: String) async throws {
        try await local.moveFolder(id: id, toFolder: folderId)
        let moved = try local.storedFolder(id: id)
        do {
            try await remote.moveFolder(id: id, toFolder: folderId)
            if let moved { try markSynced(moved) }
        } catch MoveError.folderIntoItself {
            throw MoveError.folderIntoItself
        } catch {
            // Sent with the next sync.
        }
    }

    public func folder(id: String) async throws -> Folder? {
        try await local.folder(id: id)
    }

    /// Stored here and sent with the next sync of the document, which resolves it against the
    /// backend copy, like the Compose app: sending the whole document right away could put an
    /// older copy of its content over a newer one.
    public func updateDocumentIcon(id: String, icon: IconInfo?) async throws {
        try await local.updateDocumentIcon(id: id, icon: icon)
    }

    /// Stored here first; when the backend can't be reached, the next sync of the parent folder
    /// sends it (it's newer than its last sync).
    @discardableResult
    public func updateFolder(_ folder: Folder) async throws -> Folder {
        let updated = try await local.updateFolder(folder)
        if (try? await api.sendFolders([updated])) != nil {
            try markSynced(updated)
        }
        return try await local.folder(id: updated.id) ?? updated
    }

    /// Marks the folder as synced when what's stored is still the version that was sent; a
    /// change made while it was being sent stays outdated, to be sent with the next sync.
    private func markSynced(_ sent: Folder) throws {
        guard var stored = try local.storedFolder(id: sent.id) else { return }
        let storedTime = stored.lastUpdatedAt?.millis ?? 0
        guard storedTime <= (sent.lastUpdatedAt?.millis ?? 0) else { return }
        stored.lastSyncedAt = max(Date(), Date(millis: storedTime))
        try local.store(stored)
    }

    /// Saves the editor's copy. The sync time and deleted flag are the ones stored, since the
    /// sync may have updated them while the document was being edited.
    public func save(_ document: WrDocument) async throws {
        var document = document
        if let stored = try local.storedDocument(id: document.id) {
            document.lastSyncedAt = max(stored.lastSyncedAt ?? 0, document.lastSyncedAt ?? 0)
            document.deleted = stored.deleted
            // Chosen in the sidebar, maybe while the editor had the document open.
            document.icon = stored.icon
        }
        document.workspaceId = workspaceId
        try local.store(document)
    }

    /// Hidden right away and deleted on the backend; when the backend can't be reached the
    /// deletion is sent with the next sync of the folder. Documents deleted here are never
    /// brought back by a sync.
    public func deleteDocument(id: String) async throws {
        try local.softDeleteDocument(id: id)
        try? await sendDeletion(id)
    }

    private func sendDeletion(_ id: String) async throws {
        try await remote.deleteDocument(id: id)
        try local.hardDeleteDocument(id: id)
    }

    private func sendFolderDeletion(_ id: String) async throws {
        try await remote.deleteFolder(id: id)
        try local.deleteFolderTree(id: id, soft: false)
    }

    // MARK: - Selection menu

    /// Copies are created here and sent right away; what can't be sent goes with the next sync.
    public func duplicate(ids: [String]) async throws {
        let copies = try local.duplicateReturningCopies(ids: ids)
        if (try? await api.sendFolders(copies.folders)) != nil {
            for var folder in copies.folders {
                folder.lastSyncedAt = Date()
                try local.store(folder)
            }
        }
        try? await sendAndMarkSynced(copies.documents)
    }

    /// Marks the documents and folders as favorites. A folder's favorite is part of the folder,
    /// sent with the next sync of its parent. A document's is per user on the backend and
    /// travels apart: the change is recorded (`PendingFavorite`) and sent right away; what
    /// can't be sent stays recorded, and the next sync sends it instead of taking the backend's
    /// favorite for the document.
    public func setFavorite(ids: [String], favorite: Bool) async throws {
        try await local.setFavorite(ids: ids, favorite: favorite)
        let now = Date.nowMillis
        let changes = try ids
            .filter { try local.storedDocument(id: $0) != nil }
            .map { PendingFavorite(documentId: $0, workspaceId: workspaceId, favorite: favorite, changedAt: now) }
        try local.storePendingFavorites(changes)
        try await sendPendingFavorites(changes, backendHas: nil)
    }

    /// Hidden right away, deleted on the backend, and removed here once it's confirmed.
    public func deleteItems(ids: [String]) async throws {
        for id in ids {
            if try local.storedDocument(id: id) != nil {
                try await deleteDocument(id: id)
            } else if try local.storedFolder(id: id) != nil {
                try local.deleteFolderTree(id: id, soft: true)
                try? await sendFolderDeletion(id)
            }
        }
    }

    public func saveEdit(document: WrDocument, changedSteps: [StoryStep], deletedStepIds: [String]) throws {
        var document = document
        if let stored = try local.storedDocument(id: document.id) {
            document.lastSyncedAt = max(stored.lastSyncedAt ?? 0, document.lastSyncedAt ?? 0)
            document.deleted = stored.deleted
            document.icon = stored.icon
        }
        document.workspaceId = workspaceId
        try local.saveEdit(document: document, changedSteps: changedSteps, deletedStepIds: deletedStepIds)
    }

    // MARK: - DocumentSyncing

    /// Erases the local cache of the workspace, so the next `syncWorkspaceChanges` brings it
    /// whole from the backend. A workspace sync still running ends first, so it can't write
    /// into the emptied cache. What was not sent yet is lost.
    public func eraseLocalCopy() async throws {
        if let running = workspaceSyncTask {
            _ = try? await running.value
        }
        try local.eraseAll()
        lastFolderSync = [:]
    }

    /// Makes the favorites those of the backend, like `DocumentSyncService.receiveFavorites` of
    /// the Compose app. A favorite changed here is recorded (`PendingFavorite`) and sent as soon
    /// as it is set, but it may not be there yet: the request failed (the document itself wasn't
    /// on the backend), was dropped with the screen, or is still on its way. The documents with
    /// a record keep their favorite instead of losing it to the backend, and the record is sent
    /// from here, to stay until the backend has it. The backend wins for every other document,
    /// which is how a change made on another device arrives; a document edited here is no
    /// exception, since an edit says nothing about the favorite. When the backend can't be
    /// asked, the favorites stay as they are.
    private func receiveFavorites() async throws {
        let favoriteIds: Set<String>
        do {
            favoriteIds = Set(try await api.favoriteDocumentIds())
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return
        }

        let pending = try local.storedPendingFavorites()
        try local.applyFavorites(favoriteIds, keeping: Set(pending.map(\.documentId)))
        try await sendPendingFavorites(pending, backendHas: favoriteIds)
    }

    /// Tells the backend the favorites changed here that it doesn't have yet, and forgets each
    /// record it takes; one that can't be sent stays for the next time, and the favorite with
    /// it. `backendHas` is the backend's list when just asked, so a record it agrees with is
    /// only forgotten; nil sends every record.
    private func sendPendingFavorites(_ pending: [PendingFavorite], backendHas: Set<String>?) async throws {
        for change in pending {
            if let backendHas, backendHas.contains(change.documentId) == change.favorite {
                try local.deletePendingFavorite(change)
                continue
            }
            do {
                try await remote.setFavorite(documentId: change.documentId, favorite: change.favorite)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The record stays, and the favorite with it; the next sync sends it.
                continue
            }
            // Unless the favorite changed again meanwhile: that record is newer and stays.
            try local.deletePendingFavorite(change)
        }
    }

    public func syncFolder(_ folderId: String) async throws {
        // Opening the same folder again right away doesn't need another sync.
        if let last = lastFolderSync[folderId], Date().timeIntervalSince(last) < 2 { return }

        // Deletions that couldn't be sent before go first, so the backend doesn't send those
        // documents back.
        var deletedNow: Set<String> = []
        for document in try local.storedDocuments(inFolder: folderId) where document.deleted {
            if (try? await sendDeletion(document.id)) != nil {
                deletedNow.insert(document.id)
            }
        }
        var deletedFoldersNow: Set<String> = []
        for folder in try local.storedFolders(inFolder: folderId) where folder.deleted {
            if (try? await sendFolderDeletion(folder.id)) != nil {
                deletedFoldersNow.insert(folder.id)
            }
        }

        // Like the Compose app, the whole folder is asked for (the backend doesn't return a sync
        // time to continue from), which also shows what was deleted or moved elsewhere.
        var remoteContents = try await api.folderDiff(folderId: folderId, lastSync: 0)
        remoteContents.documents.removeAll { deletedNow.contains($0.id) }
        remoteContents.folders.removeAll { deletedFoldersNow.contains($0.id) }

        // The folder as it is before anything is sent: what is outdated now was not deleted
        // elsewhere, it just hasn't reached the backend yet.
        let storedDocuments = try local.storedDocuments(inFolder: folderId)
        let storedFolders = try local.storedFolders(inFolder: folderId)
        let outdatedDocumentIds = Set(storedDocuments.filter { !$0.deleted && $0.isOutdated }.map(\.id))
        let outdatedFolders = storedFolders.filter { !$0.deleted && $0.isOutdated }

        // Documents travel one step at a time, like `FolderSync` of the Compose app: first the
        // steps deleted here, then, for every document of the workspace changed here since it
        // was sent, its edited steps and then its metadata (title, folder, icon...), stamped
        // as synced only once both are on the backend.
        let deletedHere = try await stepSync.sendDeletedSteps()
        try await stepSync.syncDocuments(try local.storedOutdatedDocuments())

        let foldersToSend = try FolderConflictHandler.handle(
            local: outdatedFolders,
            remote: remoteContents.folders,
            store: local
        )

        // Synced items the backend doesn't have in this folder anymore were deleted or moved
        // on another device.
        let remoteDocumentIds = Set(remoteContents.documents.map(\.id))
        for document in storedDocuments
        where document.lastSyncedAt != nil && !outdatedDocumentIds.contains(document.id) && !remoteDocumentIds.contains(document.id) {
            try local.hardDeleteDocument(id: document.id)
        }
        let remoteFolderIds = Set(remoteContents.folders.map(\.id))
        for folder in storedFolders where folder.lastSyncedAt != nil && !remoteFolderIds.contains(folder.id) && !outdatedFolders.contains(folder) {
            try local.hardDeleteFolder(id: folder.id)
        }

        try await api.sendFolders(foldersToSend)
        for folder in foldersToSend {
            try markSynced(folder)
        }

        // The whole tag catalogue of the workspace comes with every folder.
        let tagsToSend = try TagConflictHandler.handle(
            local: try local.storedOutdatedTags(),
            remote: remoteContents.tags,
            store: local
        )
        try await api.sendTags(tagsToSend)
        for tag in tagsToSend {
            try markSynced(tag)
        }

        // Now what changed elsewhere: the steps deleted since the last time go first, so
        // nothing received recreates them; then the documents, merged step by step. The
        // listing predates the deletions sent above, so it may still carry those steps too.
        let received = try await stepSync.receiveDeletedSteps(since: try local.stepDeletionsSyncedAt() ?? 0)
        for document in remoteContents.documents {
            try stepSync.mergeReceived(document, excluding: received.stepIds.union(deletedHere))
        }
        // Workspace-wide, in the backend's clock.
        try local.setStepDeletionsSyncedAt(received.serverTimestamp)

        // The favorites of the documents don't travel with them: they come apart, and the
        // backend wins, except for the favorites changed here that it doesn't have yet. When
        // the backend can't be asked they stay as they are; a cancelled sync stops here like
        // anywhere else.
        try await receiveFavorites()

        // Folders changed in other folders that couldn't be sent yet (a move while offline, for
        // one) go with this sync too, so they don't wait for their folder to be opened.
        await pushPendingFolders(outside: folderId)

        lastFolderSync[folderId] = Date()
    }

    /// The whole workspace, like `WorkspaceSync` of the Compose app: what changed anywhere
    /// since the last time is received, and everything changed here is sent. The diff only
    /// has what was added or changed; what was deleted or moved elsewhere comes as the
    /// backend's events, like `EventSync` of the Compose app, so nothing waits for its folder
    /// to be opened.
    ///
    /// One sync runs at a time: asked while one runs (the documents screen opening while the
    /// login sync still runs), the caller waits for it instead of receiving the workspace
    /// twice; what changes meanwhile comes with the next one.
    public func syncWorkspaceChanges() async throws {
        try await syncWorkspaceChanges(progress: { _, _ in })
    }

    /// The same, telling `progress` how many of the documents received are merged so far.
    /// A caller that joins a sync already running gets no progress.
    public func syncWorkspaceChanges(progress: @escaping (_ done: Int, _ total: Int) -> Void) async throws {
        // The repository is main-actor isolated (the package's default isolation), and nothing
        // suspends between this check and the assignment below, so two callers can't both
        // start a sync.
        if let running = workspaceSyncTask {
            try await running.value
            return
        }
        let task = Task { try await performWorkspaceSync(progress: progress) }
        workspaceSyncTask = task
        defer { workspaceSyncTask = nil }
        try await task.value
    }

    private func performWorkspaceSync(progress: (_ done: Int, _ total: Int) -> Void) async throws {
        if let last = lastFolderSync[Self.workspaceSyncKey], Date().timeIntervalSince(last) < 2 { return }

        // Deletions that couldn't be sent before go first, wherever they are, so the backend
        // doesn't send those items back.
        for document in try local.storedDeletedDocuments() {
            try? await sendDeletion(document.id)
        }
        for folder in try local.storedDeletedFolders() {
            try? await sendFolderDeletion(folder.id)
        }

        // Then what was deleted or moved elsewhere, before anything received could put it back.
        try await receiveEvents()

        // This device's time before the request: whatever changes while it runs comes again.
        let startedAt = Date.nowMillis
        let remoteContents = try await api.workspaceDiff(lastSync: try local.workspaceContentsSyncedAt() ?? 0)

        let deletedHere = try await stepSync.sendDeletedSteps()
        try await stepSync.syncDocuments(try local.storedOutdatedDocuments())

        let foldersToSend = try FolderConflictHandler.handle(
            local: try local.storedOutdatedFolders(),
            remote: remoteContents.folders,
            store: local
        )
        try await api.sendFolders(foldersToSend)
        for folder in foldersToSend {
            try markSynced(folder)
        }

        let tagsToSend = try TagConflictHandler.handle(
            local: try local.storedOutdatedTags(),
            remote: remoteContents.tags,
            store: local
        )
        try await api.sendTags(tagsToSend)
        for tag in tagsToSend {
            try markSynced(tag)
        }

        let received = try await stepSync.receiveDeletedSteps(since: try local.stepDeletionsSyncedAt() ?? 0)
        let total = remoteContents.documents.count
        progress(0, total)
        for (index, document) in remoteContents.documents.enumerated() {
            try stepSync.mergeReceived(document, excluding: received.stepIds.union(deletedHere))
            progress(index + 1, total)
        }
        try local.setStepDeletionsSyncedAt(received.serverTimestamp)

        try await receiveFavorites()

        try local.setWorkspaceContentsSyncedAt(startedAt)
        lastFolderSync[Self.workspaceSyncKey] = Date()
    }

    /// The key of `syncWorkspaceChanges` among the last syncs of the folders.
    private static let workspaceSyncKey = "wr.workspace"

    /// Applies the deletions and moves made elsewhere since the last time, from the backend's
    /// own watermark on. Events of this device's own changes come too: deleting what is
    /// already gone and moving to where it already is change nothing. When the backend can't
    /// be asked the sync goes on, like the Compose app's, and the next one brings them.
    private func receiveEvents() async throws {
        let diff: SyncEventsDiff
        do {
            diff = try await api.eventsDiff(lastEventSync: try local.eventsSyncedAt() ?? 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return
        }

        for event in diff.events {
            switch event.kind {
            case .deleteDocument:
                try local.hardDeleteDocument(id: event.entityId)
            case .deleteFolder:
                try local.deleteFolderTree(id: event.entityId, soft: false)
            case .moveDocument:
                if let newParentId = event.newParentId, try local.storedDocument(id: event.entityId) != nil {
                    try local.applyReceivedMove(documentId: event.entityId, toFolder: newParentId)
                }
            case .moveFolder:
                if let newParentId = event.newParentId, try local.storedFolder(id: event.entityId) != nil {
                    try local.applyReceivedMove(folderId: event.entityId, toFolder: newParentId)
                }
            case nil:
                continue
            }
        }
        // Workspace-wide, in the backend's clock.
        try local.setEventsSyncedAt(diff.serverTimestamp)
    }

    /// Opens the document: the backend copy is merged into the local one step by step and the
    /// result returned when something changed. The deletions pending here go first, so the
    /// copy comes without the steps deleted on this device; the ones the backend could not
    /// take are left out of it by the merge, which skips the tombstoned steps.
    public func fetchAndMerge(documentId: String) async throws -> WrDocument? {
        _ = try? await stepSync.sendDeletedSteps()
        let remoteCopy = try await api.document(id: documentId)
        guard remoteCopy.id == documentId else { return nil }
        return try stepSync.mergeReceived(remoteCopy)
    }

    public func pushSteps(
        document: WrDocument,
        changes: [StoryStep],
        deletions: [String],
        lastSyncTimestamp: Int64
    ) async throws -> Int64 {
        let requestTimestamp = Date.nowMillis
        let response = try await api.syncSteps(
            documentId: document.id,
            lastSyncTimestamp: lastSyncTimestamp,
            requestTimestamp: requestTimestamp,
            changes: changes.map { SyncAPI.StepChange(storyStep: $0, position: $0.position) },
            deletions: deletions,
            // A document just made here may not be on the backend yet: this puts it in its folder.
            document: document
        )

        // The document is in sync up to the state that was sent.
        if var stored = try local.storedDocument(id: document.id), stored.lastUpdatedAt <= document.lastUpdatedAt {
            stored.lastSyncedAt = max(requestTimestamp, stored.lastUpdatedAt)
            try local.store(stored)
        }
        return response.serverTimestamp
    }

    public func describeLinkCard(documentId: String, step: StoryStep) async throws -> StoryStep {
        let requestTimestamp = Date.nowMillis
        let described = try await api.describeLinkCard(documentId: documentId, step: step, requestTimestamp: requestTimestamp)

        // The backend has the description now: a sync from just before the request returns it.
        let synced = try await api.syncSteps(
            documentId: documentId,
            lastSyncTimestamp: requestTimestamp - 1,
            requestTimestamp: Date.nowMillis,
            changes: [],
            deletions: []
        )
        return synced.updatedSteps.first { $0.id == step.id && !($0.text ?? "").isEmpty } ?? described
    }

    /// Sends the outdated folders that aren't in `folderId`. Failures are left for the next sync.
    private func pushPendingFolders(outside folderId: String) async {
        let folders = (try? local.storedOutdatedFolders())?.filter { $0.parentId != folderId } ?? []
        if !folders.isEmpty, (try? await api.sendFolders(folders)) != nil {
            for folder in folders {
                try? markSynced(folder)
            }
        }
    }

    private func sendAndMarkSynced(_ documents: [WrDocument]) async throws {
        guard !documents.isEmpty else { return }
        try await api.sendDocuments(documents)
        let now = Date.nowMillis
        for document in documents {
            guard var stored = try local.storedDocument(id: document.id) else { continue }
            // Only mark it when it wasn't edited again while being sent.
            if stored.lastUpdatedAt <= document.lastUpdatedAt {
                stored.lastSyncedAt = max(now, stored.lastUpdatedAt)
                try local.store(stored)
            }
        }
    }
}
