import Foundation
import WrModels
import WrNetwork
import WrPersistenceCore

public final class RemoteDocumentsRepository: DocumentsRepository {
    private let client: APIClient
    public let workspaceId: String

    public init(client: APIClient, workspaceId: String) {
        self.client = client
        self.workspaceId = workspaceId
    }

    private var base: String { "api/docs/workspace/\(workspaceId)" }

    public func folderContents(folderId: String) async throws -> FolderContents {
        let contents: FolderContents = try await client.get("\(base)/folder/\(folderId)/contents")
        return FolderContents(
            folders: contents.folders.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending },
            documents: contents.documents.filter { !$0.id.isEmpty }.sorted { $0.lastUpdatedAt > $1.lastUpdatedAt }
        )
    }

    public func document(id: String) async throws -> WrDocument {
        try await client.get("\(base)/document/\(id)")
    }

    public func search(query: String) async throws -> [WrDocument] {
        try await searchAll(query: query).documents
    }

    /// One request: the backend finds the documents and the presentations together.
    public func searchAll(query: String) async throws -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchResults() }
        return try await client.get("\(base)/document/search", query: [URLQueryItem(name: "q", value: trimmed)])
    }

    public func createFolder(title: String, parentId: String) async throws -> Folder {
        struct Body: Encodable { let title: String }
        return try await client.send(.post, "\(base)/folder/\(parentId)/create", body: Body(title: title))
    }

    public func createDocument(title: String, parentId: String) async throws -> WrDocument {
        struct Body: Encodable { let document: WrDocument }
        let document = newDocument(title: title, parentId: parentId, workspaceId: workspaceId)
        return try await client.send(.post, "\(base)/document/upsert", body: Body(document: document))
    }

    public func moveDocument(id: String, toFolder folderId: String) async throws {
        try await client.perform(.post, "\(base)/document/\(id)/move", body: MoveBody(targetParentId: folderId))
    }

    public func deleteDocument(id: String) async throws {
        try await deleteDocuments(ids: [id])
    }

    public func deleteDocuments(ids: [String]) async throws {
        struct Body: Encodable { let documentIds: [String] }
        try await client.perform(.post, "\(base)/document/delete", body: Body(documentIds: ids))
    }

    public func deleteFolder(id: String) async throws {
        try await client.perform(.delete, "\(base)/folder/\(id)")
    }

    public func setFavorite(documentId: String, favorite: Bool) async throws {
        struct Body: Encodable { let favorite: Bool }
        try await client.perform(.post, "\(base)/document/\(documentId)/favorite", body: Body(favorite: favorite))
    }

    // Only the synced repository offers these; the remote one isn't used on its own.
    public func duplicate(ids: [String]) async throws { throw APIError.notFound }
    public func setFavorite(ids: [String], favorite: Bool) async throws {
        for id in ids { try await setFavorite(documentId: id, favorite: favorite) }
    }
    public func deleteItems(ids: [String]) async throws { try await deleteDocuments(ids: ids) }

    // The backend has no endpoint for a single folder; the synced repository reads its cache.
    public func folder(id: String) async throws -> Folder? { nil }

    public func updateFolder(_ folder: Folder) async throws -> Folder {
        struct Body: Encodable {
            let folders: [FolderApiBody]
            let workspaceId: String
        }
        var folder = folder
        folder.lastUpdatedAt = Date()
        try await client.perform(.post, "api/docs/workspace/folder", body: Body(folders: [folder.api], workspaceId: workspaceId))
        return folder
    }

    public func save(_ document: WrDocument) async throws {
        struct Body: Encodable { let document: WrDocument }
        try await client.perform(.post, "\(base)/document/upsert", body: Body(document: document))
    }

    public func moveFolder(id: String, toFolder folderId: String) async throws {
        guard id != folderId else { throw MoveError.folderIntoItself }

        do {
            try await client.perform(.post, "\(base)/folder/\(id)/move", body: MoveBody(targetParentId: folderId))
        } catch APIError.badRequest {
            // The backend answers 400 when the target is inside the moved folder.
            throw MoveError.folderIntoItself
        }
    }

    private struct MoveBody: Encodable {
        let targetParentId: String
    }
}
