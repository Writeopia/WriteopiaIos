import Foundation
import WrModels
import WrNetwork
import WrPersistenceCore

extension LocalDocumentsRepository {
    // MARK: - DocumentsRepository

    public func folderContents(folderId: String) async throws -> FolderContents {
        try seedIfNeeded()

        let folders = try db.query(
            "\(Self.folderColumns) FROM folder WHERE parent_id = ? AND deleted = 0",
            [.text(folderId)],
            row: folder
        ).map { folder -> Folder in
            var folder = folder
            folder.itemCount = (try? itemCount(of: folder.id)) ?? 0
            return folder
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        let documents = try db.query(
            "\(Self.documentColumns) FROM document WHERE parent_document_id = ? AND deleted = 0 ORDER BY last_updated_at DESC",
            [.text(folderId)],
            row: documentRow
        ).map(withContent)

        return FolderContents(folders: folders, documents: documents)
    }

    public func favorites() async throws -> FolderContents {
        try seedIfNeeded()

        let folders = try db.query(
            "\(Self.folderColumns) FROM folder WHERE favorite = 1 AND deleted = 0",
            row: folder
        ).map { folder -> Folder in
            var folder = folder
            folder.itemCount = (try? itemCount(of: folder.id)) ?? 0
            return folder
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        let documents = try db.query(
            "\(Self.documentColumns) FROM document WHERE favorite = 1 AND deleted = 0 ORDER BY last_updated_at DESC",
            row: documentRow
        ).map(withContent)

        return FolderContents(folders: folders, documents: documents)
    }

    public func document(id: String) async throws -> WrDocument {
        try seedIfNeeded()
        guard let document = try storedDocument(id: id), !document.deleted else {
            throw APIError.notFound
        }
        return document
    }

    /// The documents with every word of `query` in their title or inside one of their steps, by
    /// prefix and ignoring case, like the full-text search of the backend (`SearchTerms`). The
    /// SQL narrows the rows; the words are checked again on the text itself, since the JSON of a
    /// step also holds its keys. `LIKE` only folds the case of ASCII, so a word with other
    /// letters ("ótimo", which must find "Ótimo") skips the narrowing and every document is
    /// checked: the database of a workspace is small.
    public func search(query: String) async throws -> [WrDocument] {
        let terms = SearchTerms(query)
        guard !terms.isEmpty else { return [] }
        try seedIfNeeded()

        let candidates: [String]
        if terms.tokens.allSatisfy({ token in token.allSatisfy(\.isASCII) }) {
            let patterns = terms.tokens.map { token in "%\(token)%" }
            let titleClause = patterns.map { _ in "title LIKE ?" }.joined(separator: " AND ")
            let contentClause = patterns.map { _ in "content LIKE ?" }.joined(separator: " AND ")
            let byTitle = try db.query(
                "SELECT id FROM document WHERE deleted = 0 AND \(titleClause)",
                patterns.map { .text($0) },
                row: { $0.text(0) }
            )
            let byContent = try db.query(
                "SELECT DISTINCT document_id FROM story_step WHERE \(contentClause)",
                patterns.map { .text($0) },
                row: { $0.text(0) }
            )
            candidates = byTitle + byContent
        } else {
            candidates = try db.query("SELECT id FROM document WHERE deleted = 0", row: { $0.text(0) })
        }

        return try Set(candidates)
            .compactMap(storedDocument)
            .filter { !$0.deleted }
            .filter { document in
                terms.matches(document.title) ||
                    document.content.contains { step in
                        step.type.number != StoryType.drawing.number &&
                            step.text.map(terms.matches) == true
                    }
            }
            .sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }
    }

    public func createFolder(title: String, parentId: String) async throws -> Folder {
        try seedIfNeeded()
        let folder = Folder(id: UUID().uuidString, parentId: parentId, title: title, workspaceId: workspaceId)
        try store(folder)
        return folder
    }

    public func createDocument(title: String, parentId: String) async throws -> WrDocument {
        try seedIfNeeded()
        let document = newDocument(title: title, parentId: parentId, workspaceId: workspaceId)
        try store(document)
        return document
    }

    public func moveDocument(id: String, toFolder folderId: String) async throws {
        guard let stored = try storedDocument(id: id) else { throw APIError.notFound }
        // Always later than the last sync, so a move right after a sync is still sent.
        let time = max(Date.nowMillis, (stored.lastSyncedAt ?? 0) + 1)
        try db.run(
            "UPDATE document SET parent_document_id = ?, last_updated_at = ? WHERE id = ?",
            [.text(folderId), .integer(time), .text(id)]
        )
    }

    public func moveFolder(id: String, toFolder folderId: String) async throws {
        guard let stored = try storedFolder(id: id) else { throw APIError.notFound }

        // Walk up from the target: reaching the moved folder means the target is inside it.
        var ancestor: String? = folderId
        while let current = ancestor, current != Folder.rootId {
            if current == id { throw MoveError.folderIntoItself }
            ancestor = try storedFolder(id: current)?.parentId
        }

        try db.run(
            "UPDATE folder SET parent_id = ?, last_updated_at = ? WHERE id = ?",
            [.text(folderId), .integer(Self.changeTime(after: stored).millis), .text(id)]
        )
    }

    /// When a change of `folder` happens now. Always later than its last sync (times are stored
    /// in milliseconds), so a change made right after a sync still counts as not sent.
    static func changeTime(after folder: Folder) -> Date {
        guard let lastSyncedAt = folder.lastSyncedAt else { return Date() }
        return max(Date(), Date(millis: lastSyncedAt.millis + 1))
    }

    public func save(_ document: WrDocument) async throws {
        try store(keepingStoredIcon(document))
    }

    /// The editor's copy with the icon that is stored: the icon is chosen in the sidebar, maybe
    /// while the document is open, and saving the editor's older copy must not undo it.
    func keepingStoredIcon(_ document: WrDocument) throws -> WrDocument {
        guard let stored = try storedDocument(id: document.id) else { return document }
        var document = document
        document.icon = stored.icon
        return document
    }

    public func updateDocumentIcon(id: String, icon: IconInfo?) async throws {
        guard let stored = try storedDocument(id: id), !stored.deleted else { throw APIError.notFound }
        // Newer than its last sync, so the next sync sends it, like the Compose app.
        let changedAt = max(Date.nowMillis, (stored.lastSyncedAt ?? 0) + 1, stored.lastUpdatedAt + 1)
        try db.run(
            "UPDATE document SET icon = ?, icon_tint = ?, last_updated_at = ? WHERE id = ?",
            [.text(icon?.label), .integer(icon?.tint.map(Int64.init)), .integer(changedAt), .text(id)]
        )
        NotificationCenter.default.post(
            name: .documentIconChanged,
            object: id,
            userInfo: icon.map { ["icon": $0] } ?? [:]
        )
    }

    /// The private space has nothing to sync, so the document is removed for good.
    public func deleteDocument(id: String) async throws {
        try hardDeleteDocument(id: id)
    }

    // MARK: - Edition menu

    public func folder(id: String) async throws -> Folder? {
        guard var folder = try storedFolder(id: id), !folder.deleted else { return nil }
        folder.itemCount = (try? itemCount(of: folder.id)) ?? 0
        return folder
    }

    /// Only the title and the icon are taken from `folder`; the rest is what's stored, so an edit
    /// doesn't undo a move or a sync that happened meanwhile.
    @discardableResult
    public func updateFolder(_ folder: Folder) async throws -> Folder {
        guard var stored = try storedFolder(id: folder.id), !stored.deleted else { throw APIError.notFound }
        stored.title = folder.title
        stored.icon = folder.icon
        stored.lastUpdatedAt = Self.changeTime(after: stored)
        try store(stored)
        stored.itemCount = (try? itemCount(of: stored.id)) ?? 0
        return stored
    }
}
