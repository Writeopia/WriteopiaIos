import Foundation
import WrModels
import WrPersistenceCore

extension NoteEditorViewModel {
    // MARK: - Persistence and sync

    private func show(_ document: WrDocument) {
        loadedDocument = document
        tagIds = document.tagIds
        isFavorite = document.isFavorite
        writeopiaManager.documentIcon = document.icon
        writeopiaManager.loadDocument(document)
        changeCountAtLoad = writeopiaManager.changeCount
        savedSteps = Dictionary(writeopiaManager.documentContent.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Merges the backend copy into the one shown, like `fetchAndMergeFromBackend`. The merge is
    /// only shown when nothing was typed yet, so no edit is lost; otherwise the local edits win
    /// and are sent with the next sync.
    public func mergeFromBackend() async {
        guard let syncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        do {
            guard let merged = try await syncing.fetchAndMerge(documentId: documentId) else {
                lastSyncFailed = false
                return
            }
            lastSyncFailed = false
            if writeopiaManager.changeCount == changeCountAtLoad {
                show(merged)
                pushedSteps = savedSteps
            }
        } catch {
            lastSyncFailed = true
        }
    }

    /// Called on every change of the document: it's saved on the device right away, and sent to
    /// the backend after a pause in the typing.
    public func documentChanged() {
        guard hasLoaded else { return }

        // While Claude Code writes (AI mode) the writing agent stays quiet.
        if !writeopiaManager.isInputLocked { writingAgent?.storyChanged() }
        saveNow()

        guard syncing != nil else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self, pushDelay] in
            try? await Task.sleep(for: pushDelay)
            guard !Task.isCancelled else { return }
            await self?.pushNow()
        }
    }

    /// Sends what's pending right away, e.g. when leaving the editor.
    public func flush() async {
        pushTask?.cancel()
        saveNow()
        await pushNow()
    }

    /// The document as it is in the editor, with the steps changed since the last save stamped
    /// with the current time (so merges pick the newest copy of each step).
    private func documentToSave() -> (document: WrDocument, changed: Bool) {
        let now = Date.nowMillis
        var changed = false
        let steps = writeopiaManager.documentContent.map { step -> StoryStep in
            var step = step
            // A step that only moved is a change too: its position goes to the backend.
            if let saved = savedSteps[step.id], saved.hasSameContent(as: step), saved.position == step.position {
                step.lastUpdatedAt = saved.lastUpdatedAt
            } else {
                step.lastUpdatedAt = now
                changed = true
            }
            return step
        }
        if Set(steps.map(\.id)) != Set(savedSteps.keys) { changed = true }

        let base = loadedDocument ?? WrDocument(id: documentId, title: "", workspaceId: "")
        let title = writeopiaManager.title
        if title != base.title || isLocked != base.isLocked || tagIds != base.tagIds { changed = true }

        var document = base
        document.title = title
        document.content = steps
        document.isLocked = isLocked
        document.tagIds = tagIds
        if changed { document.lastUpdatedAt = now }
        return (document, changed)
    }

    /// Writes the edit to the device. With a `StepStore` (SQLite) only the changed steps are
    /// written, like `OnUpdateDocumentTracker`; other repositories get the whole document.
    func saveNow() {
        guard hasLoaded, !isDeleted else { return }
        let (document, changed) = documentToSave()
        guard changed else { return }

        let changedSteps = document.content.filter { step in
            guard let saved = savedSteps[step.id] else { return true }
            return saved != step
        }
        let currentIds = Set(document.content.map(\.id))
        let deletedIds = savedSteps.keys.filter { !currentIds.contains($0) }

        do {
            if let store = repository as? StepStore {
                try store.saveEdit(document: document, changedSteps: changedSteps, deletedStepIds: deletedIds)
            } else {
                let repository = repository
                Task { try? await repository.save(document) }
            }
            loadedDocument = document
            savedSteps = Dictionary(document.content.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        } catch {
            errorMessage = String(localized: "The document couldn't be saved on this device.")
        }
    }

    /// Sends the steps changed and deleted since the last push, like `OnUpdateStoryStepSyncTracker`.
    func pushNow() async {
        guard hasLoaded, !isDeleted, let syncing, let document = loadedDocument else { return }

        let current = document.content
        let changes = current.filter { step in
            guard let pushed = pushedSteps[step.id] else { return true }
            return !pushed.hasSameContent(as: step) || pushed.position != step.position
        }
        let currentIds = Set(current.map(\.id))
        let deletions = pushedSteps.keys.filter { !currentIds.contains($0) }
        guard !changes.isEmpty || !deletions.isEmpty else { return }

        isSyncing = true
        defer { isSyncing = false }
        do {
            lastSyncTimestamp = try await syncing.pushSteps(
                document: document,
                changes: changes,
                deletions: deletions,
                lastSyncTimestamp: lastSyncTimestamp
            )
            pushedSteps = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            lastSyncFailed = false
        } catch {
            // Kept for the next push, or the next sync of the folder sends the whole document.
            lastSyncFailed = true
        }
    }

    /// Title as it is being typed.
    public var title: String { writeopiaManager.title }

    /// Opens the document the way the side menu expects: the copy on the device is shown right
    /// away, then the backend copy is merged into it. `afterLocalLoad` runs in between, once
    /// the editor shows something. The load activity holds for the whole of it, so the side
    /// menu shows a spinner by its folders until the content is final.
    public func open(afterLocalLoad: () -> Void = {}) async {
        guard let loadActivity else {
            await loadDocument()
            afterLocalLoad()
            await mergeFromBackend()
            return
        }
        await loadActivity.track {
            await loadDocument()
            afterLocalLoad()
            await mergeFromBackend()
        }
    }

    public func loadDocument() async {
        guard !hasLoaded else { return }

        isLoading = true
        defer { isLoading = false }

        do {
            let document = try await repository.document(id: documentId)
            show(document)
            hasLoaded = true
            errorMessage = nil
            lastSyncTimestamp = document.lastSyncedAt ?? 0
            pushedSteps = savedSteps
            if let query = pendingSearchQuery {
                pendingSearchQuery = nil
                showSearch(query: query)
            }
            await reloadTags()
            writingAgent?.documentOpened(id: documentId)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.userMessage
        }
    }
}
