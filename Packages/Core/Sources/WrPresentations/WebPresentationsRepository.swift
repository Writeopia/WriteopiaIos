import Foundation
import WrModels
import WrNetwork
import WrPersistenceCore

/// The presentations of the workspace, as the documents menu shows them: a local copy of each
/// card (title, link, folder, favorite; never the page), so they show offline. Moves and favorites
/// are kept here first and sent to the backend by `sync`, like the pending favorites of the
/// documents; publishing and deleting need the backend. Mirrors `WebPresentationsRepository.kt`.
public final class WebPresentationsRepository {
    private let store: WebPresentationStoring
    private let api: WebPresentationPublishing?
    public let workspaceId: String

    public init(store: WebPresentationStoring, api: WebPresentationPublishing?, workspaceId: String) {
        self.store = store
        self.api = api
        self.workspaceId = workspaceId
    }

    /// The local copies of the workspace's presentations.
    public func presentations() -> [WebPresentation] {
        ((try? store.storedWebPresentations(workspaceId: workspaceId)) ?? []).map(\.presentation)
    }

    /// Sends what changed here, then reads the backend's list and keeps it, the changes the backend
    /// didn't take yet aside. False when the backend couldn't be reached (the copy stays).
    /// One sync at a time per workspace: each waits for the one before it, so an older request
    /// can never reach the backend after a newer one and undo a later move or favorite.
    @discardableResult
    public func sync() async -> Bool {
        let previous = Self.syncs[workspaceId]
        let task = Task { () -> Bool in
            _ = await previous?.value
            return await syncNow()
        }
        Self.syncs[workspaceId] = task
        return await task.value
    }

    private func syncNow() async -> Bool {
        guard let api else { return false }
        // A failed read is not an empty list: nothing is sent nor reconciled then.
        guard let local = try? store.storedWebPresentations(workspaceId: workspaceId) else { return false }
        for stored in local where stored.pendingFolder || stored.pendingFavorite {
            do {
                _ = try await api.update(
                    id: stored.presentation.id,
                    folderId: stored.pendingFolder ? stored.presentation.folderId : nil,
                    favorite: stored.pendingFavorite ? stored.presentation.favorite : nil
                )
                acknowledge(stored)
            } catch APIError.notFound {
                Self.locked { try? store.deleteWebPresentations(ids: [stored.presentation.id]) }
            } catch {
                // Kept for the next sync.
            }
        }

        guard let remote = try? await api.workspacePresentations() else { return false }
        return Self.locked { () -> Bool in
            guard let current = try? store.storedWebPresentations(workspaceId: workspaceId) else { return false }
            let mine = Dictionary(current.map { ($0.presentation.id, $0) }, uniquingKeysWith: { first, _ in first })
            // A page deleted while the list was on its way stays out of it.
            let kept = remote.filter { !Self.deleted[workspaceId, default: []].contains($0.id) }.map { presentation -> StoredWebPresentation in
                var copy = StoredWebPresentation(presentation: presentation, workspaceId: workspaceId)
                if let local = mine[presentation.id] {
                    if local.pendingFolder {
                        copy.presentation.folderId = local.presentation.folderId
                        copy.pendingFolder = true
                    }
                    if local.pendingFavorite {
                        copy.presentation.favorite = local.presentation.favorite
                        copy.pendingFavorite = true
                    }
                }
                return copy
            }
            // Gone from the backend: deleted, here or on another device.
            let gone = Set(mine.keys).subtracting(kept.map(\.presentation.id))
            do {
                try store.deleteWebPresentations(ids: Array(gone))
                try store.storeWebPresentations(kept)
            } catch {
                return false
            }
            return true
        }
    }

    /// Clears the pending flags of what `sent` carried, only where the card still holds the value
    /// sent: a move or a favorite made while the request was on its way stays pending.
    private func acknowledge(_ sent: StoredWebPresentation) {
        Self.locked {
            guard let now = (try? store.storedWebPresentations(workspaceId: workspaceId))?
                .first(where: { $0.presentation.id == sent.presentation.id }) else { return }
            var acknowledged = now
            if sent.pendingFolder, now.presentation.folderId == sent.presentation.folderId {
                acknowledged.pendingFolder = false
            }
            if sent.pendingFavorite, now.presentation.favorite == sent.presentation.favorite {
                acknowledged.pendingFavorite = false
            }
            if acknowledged.pendingFolder != now.pendingFolder || acknowledged.pendingFavorite != now.pendingFavorite {
                try? store.storeWebPresentations([acknowledged])
            }
        }
    }

    /// Moves the presentations to `folderId` here, to send with the next `sync`.
    public func move(ids: [String], to folderId: String) {
        change(ids) {
            $0.presentation.folderId = folderId
            $0.pendingFolder = true
        }
    }

    /// Marks the presentations as favorites (or not) here, to send with the next `sync`.
    public func setFavorite(ids: [String], favorite: Bool) {
        change(ids) {
            $0.presentation.favorite = favorite
            $0.pendingFavorite = true
        }
    }

    /// Where to open the presentation now: see `WebPresentationSharing.link`.
    public func link(for presentation: WebPresentation) async throws -> String {
        guard let api else { throw WebPresentationError("This app can't open presentations.") }
        return try await api.link(for: presentation)
    }

    /// Makes the presentation public at its link, or private again. Needs the network.
    public func setPublished(id: String, published: Bool) async throws {
        guard let api else { throw WebPresentationError("This app can't publish presentations.") }
        let presentation = try await api.setPublished(id: id, published: published)
        try Self.locked {
            // Only the link and what goes with it: a move or a favorite made here may be pending.
            guard let stored = try store.storedWebPresentations(workspaceId: workspaceId)
                .first(where: { $0.presentation.id == id }) else { return }
            var copy = stored
            copy.presentation = presentation
            if stored.pendingFolder { copy.presentation.folderId = stored.presentation.folderId }
            if stored.pendingFavorite { copy.presentation.favorite = stored.presentation.favorite }
            try store.storeWebPresentations([copy])
        }
    }

    /// Deletes the presentations on the backend and their cards here. Needs the network: the ones
    /// that could not be deleted stay, and the first reason is thrown.
    public func delete(ids: [String]) async throws {
        guard let api else { throw WebPresentationError("This app can't delete presentations.") }
        var removed: [String] = []
        var failure: Error?
        for id in ids {
            do {
                try await api.delete(id: id)
                removed.append(id)
            } catch {
                failure = failure ?? error
            }
        }
        try Self.locked {
            Self.deleted[workspaceId, default: []].formUnion(removed)
            // The backend has let them go: a failure here is thrown, and a retry (404 = gone) cleans up.
            try store.deleteWebPresentations(ids: removed)
        }
        if let failure { throw failure }
    }

    private func change(_ ids: [String], _ transform: (inout StoredWebPresentation) -> Void) {
        let wanted = Set(ids)
        Self.locked {
            let changed = ((try? store.storedWebPresentations(workspaceId: workspaceId)) ?? [])
                .filter { wanted.contains($0.presentation.id) }
                .map { stored -> StoredWebPresentation in
                    var copy = stored
                    transform(&copy)
                    return copy
                }
            guard !changed.isEmpty else { return }
            try? store.storeWebPresentations(changed)
        }
    }

    // A repository is made each time the session is asked for one, so what they share is here.
    // Every read-modify-write of the local copies goes under the lock (never across an await).
    private static let lock = NSLock()
    /// The presentations deleted from this app, by workspace: ids are never reused, so a
    /// backend list that was read before the deletion can't bring them back.
    nonisolated(unsafe) private static var deleted: [String: Set<String>] = [:]
    /// The last sync asked for in each workspace, which the next one waits for.
    private static var syncs: [String: Task<Bool, Never>] = [:]

    private static func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
