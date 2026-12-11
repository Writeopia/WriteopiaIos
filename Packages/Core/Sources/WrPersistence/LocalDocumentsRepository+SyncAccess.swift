import WrModels

extension LocalDocumentsRepository {
    // MARK: - Pending favorites, used by the sync

    /// The favorites changed here that the backend has not been told about yet, oldest first.
    public func storedPendingFavorites() throws -> [PendingFavorite] {
        try db.query(
            "SELECT document_id, workspace_id, favorite, changed_at FROM pending_favorite ORDER BY changed_at"
        ) { row in
            guard let documentId = row.text(0) else { return nil }
            return PendingFavorite(
                documentId: documentId,
                workspaceId: row.text(1) ?? workspaceId,
                favorite: (row.integer(2) ?? 0) != 0,
                changedAt: row.integer(3) ?? 0
            )
        }
    }

    /// Records favorites changed here, one record per document: a new change replaces the older.
    public func storePendingFavorites(_ changes: [PendingFavorite]) throws {
        try db.transaction {
            for change in changes {
                try db.run(
                    "INSERT OR REPLACE INTO pending_favorite (document_id, workspace_id, favorite, changed_at) VALUES (?, ?, ?, ?)",
                    [.text(change.documentId), .text(change.workspaceId), .bool(change.favorite), .integer(change.changedAt)]
                )
            }
        }
    }

    /// Forgets the record once the backend has the change, unless the favorite changed again
    /// since: a newer record stays.
    public func deletePendingFavorite(_ change: PendingFavorite) throws {
        try db.run(
            "DELETE FROM pending_favorite WHERE document_id = ? AND changed_at <= ?",
            [.text(change.documentId), .integer(change.changedAt)]
        )
    }

    /// Removes steps deleted elsewhere. No tombstone is kept: the backend has one already.
    public func deleteSteps(ids stepIds: [String]) throws {
        try db.transaction {
            for id in stepIds {
                try db.run("DELETE FROM story_step WHERE id = ?", [.text(id)])
            }
        }
    }

    /// The ids among `stepIds` with a tombstone: a sync must not write them.
    package func tombstonedIds(among stepIds: [String]) throws -> Set<String> {
        var found: Set<String> = []
        for id in stepIds {
            let rows = try db.query("SELECT step_id FROM story_step_tombstone WHERE step_id = ?", [.text(id)]) { $0.text(0) }
            if !rows.isEmpty { found.insert(id) }
        }
        return found
    }

    /// Where the next request for the deletions made elsewhere starts from: the backend's time
    /// (epoch milliseconds) before it answered the last one; nil before the first time.
    public func stepDeletionsSyncedAt() throws -> Int64? {
        try meta("step_deletions_synced_at").flatMap(Int64.init)
    }

    public func setStepDeletionsSyncedAt(_ millis: Int64) throws {
        try setMeta("step_deletions_synced_at", String(millis))
    }

    /// Where the next request for what changed in the whole workspace starts from (epoch
    /// milliseconds, this device's clock before the last request); nil before the first time.
    public func workspaceContentsSyncedAt() throws -> Int64? {
        try meta("workspace_contents_synced_at").flatMap(Int64.init)
    }

    public func setWorkspaceContentsSyncedAt(_ millis: Int64) throws {
        try setMeta("workspace_contents_synced_at", String(millis))
    }

    /// Where the next request for the deletions and moves made elsewhere (the backend's sync
    /// events) starts from: the backend's time (epoch milliseconds) when it answered the last
    /// one, like `Workspace.lastEventSync` of the Compose app; nil before the first time.
    public func eventsSyncedAt() throws -> Int64? {
        try meta("events_synced_at").flatMap(Int64.init)
    }

    public func setEventsSyncedAt(_ millis: Int64) throws {
        try setMeta("events_synced_at", String(millis))
    }

    // MARK: - Direct access, used by the sync

    /// The document with `id`, including soft deleted ones.
    public func storedDocument(id: String) throws -> WrDocument? {
        try db.query("\(Self.documentColumns) FROM document WHERE id = ?", [.text(id)], row: documentRow)
            .first
            .map(withContent)
    }

    public func storedFolder(id: String) throws -> Folder? {
        try db.query("\(Self.folderColumns) FROM folder WHERE id = ?", [.text(id)], row: folder).first
    }

    /// Documents directly inside `folderId`, soft deleted ones included.
    public func storedDocuments(inFolder folderId: String) throws -> [WrDocument] {
        try db.query(
            "\(Self.documentColumns) FROM document WHERE parent_document_id = ?",
            [.text(folderId)],
            row: documentRow
        ).map(withContent)
    }

    /// Documents changed since they were last sent, wherever they are (edited, created or moved
    /// while the backend couldn't be reached).
    public func storedOutdatedDocuments() throws -> [WrDocument] {
        try db.query(
            "\(Self.documentColumns) FROM document WHERE deleted = 0 AND (last_synced_at IS NULL OR last_updated_at > last_synced_at)",
            row: documentRow
        ).map(withContent)
    }

    /// Folders changed since they were last sent, wherever they are.
    public func storedOutdatedFolders() throws -> [Folder] {
        try db.query(
            "\(Self.folderColumns) FROM folder WHERE deleted = 0 AND (last_synced_at IS NULL OR last_updated_at > last_synced_at)",
            row: folder
        )
    }

    /// Folders directly inside `folderId`, soft deleted ones included.
    public func storedFolders(inFolder folderId: String) throws -> [Folder] {
        try db.query("\(Self.folderColumns) FROM folder WHERE parent_id = ?", [.text(folderId)], row: folder)
    }

    /// Documents deleted here that the backend hasn't confirmed yet, wherever they are.
    public func storedDeletedDocuments() throws -> [WrDocument] {
        try db.query("\(Self.documentColumns) FROM document WHERE deleted = 1", row: documentRow).map(withContent)
    }

    /// Folders deleted here that the backend hasn't confirmed yet, wherever they are.
    public func storedDeletedFolders() throws -> [Folder] {
        try db.query("\(Self.folderColumns) FROM folder WHERE deleted = 1", row: folder)
    }

    /// A move made elsewhere, received from the backend: the document goes to its new folder
    /// as it is, with no change of its own to send, unlike `moveDocument`.
    public func applyReceivedMove(documentId: String, toFolder folderId: String) throws {
        try db.run("UPDATE document SET parent_document_id = ? WHERE id = ?", [.text(folderId), .text(documentId)])
    }

    /// A move made elsewhere, received from the backend, like `applyReceivedMove`.
    public func applyReceivedMove(folderId: String, toFolder parentId: String) throws {
        try db.run("UPDATE folder SET parent_id = ? WHERE id = ?", [.text(parentId), .text(folderId)])
    }

    /// Stores the whole document, replacing its steps. A step deleted here (it has a tombstone
    /// the backend doesn't know of yet) is never written back.
    public func store(_ document: WrDocument) throws {
        let tombstoned = try tombstonedIds(among: document.content.map(\.id))
        try db.transaction {
            try writeMetadata(document)
            try db.run("DELETE FROM story_step WHERE document_id = ?", [.text(document.id)])
            for step in document.content where !tombstoned.contains(step.id) {
                try writeStep(step, documentId: document.id)
            }
        }
    }

    /// Stores the document's metadata and tags; its steps are left as they are.
    public func storeMetadata(_ document: WrDocument) throws {
        try db.transaction {
            try writeMetadata(document)
        }
    }

    /// Writes these steps of the document, the rest untouched; a step deleted here is skipped.
    public func storeSteps(_ steps: [StoryStep], documentId: String) throws {
        let tombstoned = try tombstonedIds(among: steps.map(\.id))
        try db.transaction {
            for step in steps where !tombstoned.contains(step.id) {
                try writeStep(step, documentId: documentId)
            }
        }
    }

    public func store(_ folder: Folder) throws {
        try db.run(
            """
            INSERT OR REPLACE INTO folder
            (id, parent_id, workspace_id, title, created_at, last_updated_at, last_synced_at, favorite, icon, icon_tint, deleted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(folder.id), .text(folder.parentId), .text(folder.workspaceId), .text(folder.title),
                .integer(folder.createdAt?.millis), .integer(folder.lastUpdatedAt?.millis), .integer(folder.lastSyncedAt?.millis),
                .bool(folder.favorite), .text(folder.icon?.label), .integer(folder.icon?.tint.map(Int64.init)),
                .bool(folder.deleted),
            ]
        )
    }

    /// Removes the document from this device for good (it was deleted elsewhere).
    public func hardDeleteDocument(id: String) throws {
        try db.transaction {
            try db.run("DELETE FROM document_tag_link WHERE document_id = ?", [.text(id)])
            try db.run("DELETE FROM story_step WHERE document_id = ?", [.text(id)])
            try db.run("DELETE FROM story_step_tombstone WHERE document_id = ?", [.text(id)])
            try db.run("DELETE FROM document WHERE id = ?", [.text(id)])
        }
    }


    public func hardDeleteFolder(id: String) throws {
        try db.run("DELETE FROM folder WHERE id = ?", [.text(id)])
    }
}
