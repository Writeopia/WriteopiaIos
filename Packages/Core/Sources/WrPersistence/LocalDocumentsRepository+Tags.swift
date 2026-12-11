import Foundation
import WrModels

extension LocalDocumentsRepository {
    // MARK: - Tags

    private static let tagColumns = """
        SELECT id, workspace_id, name, description, created_at, last_updated_at, last_synced_at, deleted
        """

    private func tag(_ row: SQLiteDatabase.Row) -> DocumentTag? {
        guard let id = row.text(0) else { return nil }
        return DocumentTag(
            id: id,
            workspaceId: row.text(1) ?? workspaceId,
            name: row.text(2) ?? "",
            description: row.text(3) ?? "",
            createdAt: row.integer(4) ?? 0,
            lastUpdatedAt: row.integer(5) ?? 0,
            lastSyncedAt: row.integer(6),
            deleted: row.bool(7)
        )
    }

    public func tags() async throws -> [DocumentTag] {
        try storedTags()
    }

    public func documents(withTag tagId: String) async throws -> [WrDocument] {
        try db.query(
            """
            \(Self.documentColumns) FROM document
            WHERE deleted = 0 AND id IN (SELECT document_id FROM document_tag_link WHERE tag_id = ?)
            ORDER BY last_updated_at DESC
            """,
            [.text(tagId)],
            row: documentRow
        ).map(withContent)
    }

    public func allContents() async throws -> FolderContents {
        try seedIfNeeded()
        let folders = try db.query("\(Self.folderColumns) FROM folder WHERE deleted = 0", row: folder)
        let documents = try db.query(
            "\(Self.documentColumns) FROM document WHERE deleted = 0 ORDER BY last_updated_at DESC",
            row: documentRow
        )
        return FolderContents(folders: folders, documents: documents)
    }

    public func saveTag(_ tag: DocumentTag) async throws {
        try storeTag(tag)
    }

    /// The tags of the workspace that are not tombstones, by name.
    public func storedTags() throws -> [DocumentTag] {
        try db.query("\(Self.tagColumns) FROM document_tag WHERE deleted = 0 ORDER BY name", row: tag)
    }

    /// Every tag, tombstones included: what the sync compares.
    public func storedAllTags() throws -> [DocumentTag] {
        try db.query("\(Self.tagColumns) FROM document_tag ORDER BY name", row: tag)
    }

    /// Tags changed since they were last sent, tombstones included.
    public func storedOutdatedTags() throws -> [DocumentTag] {
        try db.query(
            "\(Self.tagColumns) FROM document_tag WHERE last_synced_at IS NULL OR last_updated_at > last_synced_at",
            row: tag
        )
    }

    public func storedTag(id: String) throws -> DocumentTag? {
        try db.query("\(Self.tagColumns) FROM document_tag WHERE id = ?", [.text(id)], row: tag).first
    }

    public func storeTag(_ tag: DocumentTag) throws {
        try db.run(
            """
            INSERT OR REPLACE INTO document_tag
            (id, workspace_id, name, description, created_at, last_updated_at, last_synced_at, deleted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(tag.id), .text(tag.workspaceId.isEmpty ? workspaceId : tag.workspaceId), .text(tag.name),
                .text(tag.description), .integer(tag.createdAt), .integer(tag.lastUpdatedAt),
                .integer(tag.lastSyncedAt), .bool(tag.deleted),
            ]
        )
    }

    /// Marks the tag deleted and bumps its time, so the removal syncs like an edit.
    public func softDeleteTag(id: String) throws {
        try db.run("UPDATE document_tag SET deleted = 1, last_updated_at = ? WHERE id = ?", [.integer(Date.nowMillis), .text(id)])
    }

    private func tagIds(of documentId: String) throws -> [String] {
        try db.query("SELECT tag_id FROM document_tag_link WHERE document_id = ? ORDER BY tag_id", [.text(documentId)]) { $0.text(0) }
    }

    /// The document's links are replaced whole, like its steps.
    private func writeTagLinks(_ document: WrDocument) throws {
        try db.run("DELETE FROM document_tag_link WHERE document_id = ?", [.text(document.id)])
        for tagId in document.tagIds {
            try db.run("INSERT OR IGNORE INTO document_tag_link (document_id, tag_id) VALUES (?, ?)", [.text(document.id), .text(tagId)])
        }
    }

    static let documentColumns = """
        SELECT id, title, created_at, last_updated_at, last_synced_at, workspace_id, favorite,
        parent_document_id, icon, icon_tint, is_locked, published, deleted
        """

    static let folderColumns = """
        SELECT id, parent_id, workspace_id, title, created_at, last_updated_at, last_synced_at,
        favorite, icon, icon_tint, deleted
        """

    func documentRow(_ row: SQLiteDatabase.Row) -> WrDocument? {
        guard let id = row.text(0) else { return nil }
        let parentId = row.text(7)
        return WrDocument(
            id: id,
            title: row.text(1) ?? "",
            workspaceId: row.text(5) ?? workspaceId,
            createdAt: row.integer(2) ?? 0,
            lastUpdatedAt: row.integer(3) ?? 0,
            isFavorite: row.bool(6),
            parentId: parentId,
            lastSyncedAt: row.integer(4),
            isLocked: row.bool(10),
            published: row.bool(11),
            deleted: row.bool(12),
            icon: row.text(8).map { IconInfo(label: $0, tint: row.integer(9).map(Int.init)) },
            tagIds: (try? tagIds(of: id)) ?? []
        )
    }

    func folder(_ row: SQLiteDatabase.Row) -> Folder? {
        guard let id = row.text(0) else { return nil }
        return Folder(
            id: id,
            parentId: row.text(1) ?? Folder.rootId,
            title: row.text(3) ?? "",
            workspaceId: row.text(2) ?? workspaceId,
            favorite: row.bool(7),
            icon: row.text(8).map { IconInfo(label: $0, tint: row.integer(9).map(Int.init)) },
            createdAt: row.integer(4).map(Date.init(millis:)),
            lastUpdatedAt: row.integer(5).map(Date.init(millis:)),
            lastSyncedAt: row.integer(6).map(Date.init(millis:)),
            deleted: row.bool(10)
        )
    }

    func withContent(_ document: WrDocument) -> WrDocument {
        var document = document
        document.content = (try? steps(of: document.id)) ?? []
        return document
    }

    private func steps(of documentId: String) throws -> [StoryStep] {
        try db.query(
            "SELECT content, position, last_updated_at, depth FROM story_step WHERE document_id = ? ORDER BY position",
            [.text(documentId)]
        ) { row in
            guard let json = row.text(0), var step = try? decoder.decode(StoryStep.self, from: Data(json.utf8)) else {
                return nil
            }
            step.position = row.text(1) ?? step.position
            step.lastUpdatedAt = row.integer(2) ?? step.lastUpdatedAt
            if step.type.number != StoryType.title.number {
                step.depth = StoryStep.clampedDepth(Int(row.integer(3) ?? 0))
            }
            return step
        }
    }

    func writeMetadata(_ document: WrDocument) throws {
        let parentId = document.parentId.flatMap { $0.isEmpty ? nil : $0 } ?? Folder.rootId
        try db.run(
            """
            INSERT INTO document
            (id, title, created_at, last_updated_at, last_synced_at, workspace_id, favorite, parent_document_id,
             icon, icon_tint, is_locked, published, deleted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title, created_at = excluded.created_at, last_updated_at = excluded.last_updated_at,
                last_synced_at = excluded.last_synced_at, workspace_id = excluded.workspace_id,
                favorite = excluded.favorite, parent_document_id = excluded.parent_document_id,
                icon = excluded.icon, icon_tint = excluded.icon_tint, is_locked = excluded.is_locked,
                published = excluded.published, deleted = excluded.deleted
            """,
            [
                .text(document.id), .text(document.title), .integer(document.createdAt), .integer(document.lastUpdatedAt),
                .integer(document.lastSyncedAt), .text(document.workspaceId.isEmpty ? workspaceId : document.workspaceId),
                .bool(document.isFavorite), .text(parentId), .text(document.icon?.label),
                .integer(document.icon?.tint.map(Int64.init)), .bool(document.isLocked), .bool(document.published),
                .bool(document.deleted),
            ]
        )
        try writeTagLinks(document)
    }

    func writeStep(_ step: StoryStep, documentId: String) throws {
        let json = String(decoding: try encoder.encode(step), as: UTF8.self)
        try db.run(
            "INSERT OR REPLACE INTO story_step (id, document_id, position, last_updated_at, content, depth) VALUES (?, ?, ?, ?, ?, ?)",
            [.text(step.id), .text(documentId), .text(step.position), .integer(step.lastUpdatedAt), .text(json), .integer(Int64(step.depth))]
        )
    }

    func itemCount(of folderId: String) throws -> Int {
        let folders = try db.query("SELECT COUNT(*) FROM folder WHERE parent_id = ? AND deleted = 0", [.text(folderId)]) { $0.integer(0) }
        let documents = try db.query("SELECT COUNT(*) FROM document WHERE parent_document_id = ? AND deleted = 0", [.text(folderId)]) { $0.integer(0) }
        return Int((folders.first ?? 0) + (documents.first ?? 0))
    }
}
