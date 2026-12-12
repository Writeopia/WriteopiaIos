import Foundation
import WrModels
import WrPersistence

// MARK: - Conflicts

/// Settles the folders changed here and on the backend. Mirrors `FolderConflictHandler`.
public enum FolderConflictHandler {
    public static func handle(
        local: [Folder],
        remote: [Folder],
        store: LocalDocumentsRepository
    ) throws -> [Folder] {
        var toSend: [Folder] = []
        let localById = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for external in remote {
            let stored = try store.storedFolder(id: external.id)
            if stored?.deleted == true { continue }

            // A folder changed here but not sent yet may be outside `local`: when it was moved to
            // another folder, the backend still lists it in the old one. The local change wins, or
            // the move would be undone.
            let changedHere = localById[external.id] ?? stored.flatMap { $0.isOutdated ? $0 : nil }
            if let mine = changedHere,
               (mine.lastUpdatedAt ?? .distantPast) >= (external.lastUpdatedAt ?? .distantPast) {
                toSend.append(mine)
                try store.store(mine)
            } else {
                var synced = external
                synced.lastSyncedAt = Date()
                try store.store(synced)
            }
        }

        let remoteIds = Set(remote.map(\.id))
        toSend += local.filter { !remoteIds.contains($0.id) }
        return toSend
    }
}

/// Settles the tag catalogue changed here and on the backend. Mirrors `DocumentTagConflictHandler`
/// of the Kotlin app: the copy updated last wins, a tag deleted here is never brought back (its
/// tombstone goes up instead), and what came from this device is returned to be sent.
public enum TagConflictHandler {
    public static func handle(
        local: [DocumentTag],
        remote: [DocumentTag],
        store: LocalDocumentsRepository
    ) throws -> [DocumentTag] {
        var toSend: [DocumentTag] = []
        let localById = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for external in remote {
            let existing = try localById[external.id] ?? store.storedTag(id: external.id)
            guard let existing else {
                var synced = external
                synced.lastSyncedAt = external.lastUpdatedAt
                try store.storeTag(synced)
                continue
            }
            if existing.lastUpdatedAt >= external.lastUpdatedAt {
                if let mine = localById[external.id] { toSend.append(mine) }
            } else {
                var synced = external
                synced.lastSyncedAt = external.lastUpdatedAt
                try store.storeTag(synced)
            }
        }

        let remoteIds = Set(remote.map(\.id))
        toSend += local.filter { !remoteIds.contains($0.id) }
        return toSend
    }
}
