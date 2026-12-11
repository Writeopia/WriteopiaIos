import WrModels

extension LocalDocumentsRepository {
    // MARK: - Published presentations (the local copy of their cards)

    public func storedWebPresentations(workspaceId: String) throws -> [StoredWebPresentation] {
        try db.query(
            """
            SELECT id, document_id, folder_id, title, url, favorite, created_at, updated_at, pending_folder, pending_favorite
            FROM web_presentation WHERE workspace_id = ?
            """,
            [.text(workspaceId)]
        ) { row in
            guard let id = row.text(0) else { return nil }
            return StoredWebPresentation(
                presentation: WebPresentation(
                    id: id,
                    documentId: row.text(1) ?? "",
                    title: row.text(3) ?? "",
                    url: row.text(4) ?? "",
                    updatedAt: row.integer(7) ?? 0,
                    folderId: row.text(2) ?? WebPresentation.rootFolder,
                    favorite: (row.integer(5) ?? 0) != 0,
                    createdAt: row.integer(6) ?? 0
                ),
                workspaceId: workspaceId,
                pendingFolder: (row.integer(8) ?? 0) != 0,
                pendingFavorite: (row.integer(9) ?? 0) != 0
            )
        }
    }

    public func storeWebPresentations(_ presentations: [StoredWebPresentation]) throws {
        try db.transaction {
            for stored in presentations {
                let presentation = stored.presentation
                try db.run(
                    """
                    INSERT OR REPLACE INTO web_presentation
                    (id, workspace_id, document_id, folder_id, title, url, favorite, created_at, updated_at, pending_folder, pending_favorite)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    [
                        .text(presentation.id), .text(stored.workspaceId), .text(presentation.documentId),
                        .text(presentation.folderId), .text(presentation.title), .text(presentation.url),
                        .bool(presentation.favorite), .integer(presentation.createdAt), .integer(presentation.updatedAt),
                        .bool(stored.pendingFolder), .bool(stored.pendingFavorite),
                    ]
                )
            }
        }
    }

    public func deleteWebPresentations(ids: [String]) throws {
        try db.transaction {
            for id in ids {
                try db.run("DELETE FROM web_presentation WHERE id = ?", [.text(id)])
            }
        }
    }
}
