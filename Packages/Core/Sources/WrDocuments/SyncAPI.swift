import Foundation
import WrModels
import WrNetwork

// MARK: - API

/// Sync endpoints of the documents service.
public final class SyncAPI {
    private let client: APIClient
    private let workspaceId: String

    public init(client: APIClient, workspaceId: String) {
        self.client = client
        self.workspaceId = workspaceId
    }

    /// Documents of `folderId` synced after `lastSync` (epoch ms), and all its subfolders.
    public func folderDiff(folderId: String, lastSync: Int64) async throws -> FolderContents {
        struct Body: Encodable {
            let folderId: String
            let workspaceId: String
            let lastFolderSync: Int64
            let orderBy = "last_updated_at"
        }
        return try await client.send(
            .post,
            "api/docs/workspace/document/folder/diff",
            body: Body(folderId: folderId, workspaceId: workspaceId, lastFolderSync: lastSync)
        )
    }

    /// Documents and folders of the whole workspace synced after `lastSync` (epoch ms), with
    /// the tag catalogue.
    public func workspaceDiff(lastSync: Int64) async throws -> FolderContents {
        struct Body: Encodable {
            let workspaceId: String
            let lastSync: Int64
            let orderBy = "last_updated_at"
        }
        return try await client.send(
            .post,
            "api/docs/workspace/diff",
            body: Body(workspaceId: workspaceId, lastSync: lastSync)
        )
    }

    /// The ids of the documents the user marked as favorites in the workspace. Favorites are
    /// per user and kept apart from the documents on the backend, so a document favorited
    /// elsewhere doesn't come back changed in the folder diff.
    public func favoriteDocumentIds() async throws -> [String] {
        try await client.get("api/docs/workspace/\(workspaceId)/user/favorites")
    }

    /// The deletions and moves made in the workspace after `lastEventSync` (epoch ms, the
    /// backend's clock), oldest first, like `EventSync` of the Compose app receives them.
    public func eventsDiff(lastEventSync: Int64) async throws -> SyncEventsDiff {
        struct Body: Encodable {
            let workspaceId: String
            let lastEventSync: Int64
        }
        return try await client.send(
            .post,
            "api/docs/workspace/events/diff",
            body: Body(workspaceId: workspaceId, lastEventSync: lastEventSync)
        )
    }

    public func sendDocuments(_ documents: [WrDocument]) async throws {
        guard !documents.isEmpty else { return }
        struct Body: Encodable {
            let documents: [WrDocument]
            let workspaceId: String
        }
        let stripped = documents.map { document -> WrDocument in
            var document = document
            document.workspaceId = workspaceId
            return document
        }
        try await client.perform(.post, "api/docs/workspace/document", body: Body(documents: stripped, workspaceId: workspaceId))
    }

    public func sendFolders(_ folders: [Folder]) async throws {
        guard !folders.isEmpty else { return }
        struct Body: Encodable {
            let folders: [FolderApiBody]
            let workspaceId: String
        }
        try await client.perform(.post, "api/docs/workspace/folder", body: Body(folders: folders.map(\.api), workspaceId: workspaceId))
    }

    /// Upserts tags of the workspace catalogue.
    public func sendTags(_ tags: [DocumentTag]) async throws {
        guard !tags.isEmpty else { return }
        struct Body: Encodable {
            let tags: [DocumentTag]
            let workspaceId: String
        }
        let owned = tags.map { tag -> DocumentTag in
            var tag = tag
            tag.workspaceId = workspaceId
            return tag
        }
        try await client.perform(.post, "api/docs/workspace/tag", body: Body(tags: owned, workspaceId: workspaceId))
    }

    public func document(id: String) async throws -> WrDocument {
        try await client.get("api/docs/workspace/\(workspaceId)/document/\(id)")
    }

    /// Tells the backend which steps this device deleted, like `DocumentsApi.deleteStorySteps`.
    /// Sent before any content, so a step the backend still has is deleted there instead of
    /// coming back here.
    public func deleteSteps(_ tombstones: [StepTombstone]) async throws {
        guard !tombstones.isEmpty else { return }
        struct Tombstone: Encodable {
            let stepId: String
            let documentId: String
        }
        struct Body: Encodable {
            let tombstones: [Tombstone]
        }
        try await client.perform(
            .post,
            "api/docs/workspace/\(workspaceId)/steps/delete",
            body: Body(tombstones: tombstones.map { Tombstone(stepId: $0.stepId, documentId: $0.documentId) })
        )
    }

    public struct DeletedStepsResponse: Decodable {
        public let stepIds: [String]
        public let serverTimestamp: Int64
    }

    /// The ids of the steps deleted in the workspace, on any device, after `since` (epoch ms),
    /// with the backend's time before it looked: the next request asks from there, in the
    /// backend's clock.
    public func deletedSteps(since: Int64) async throws -> DeletedStepsResponse {
        try await client.get(
            "api/docs/workspace/\(workspaceId)/steps/deleted",
            query: [URLQueryItem(name: "since", value: String(since))]
        )
    }

    public struct StepChange: Encodable, Equatable {
        public let storyStep: StoryStep
        public let position: String
    }

    public struct StepSyncResponse: Decodable {
        public let serverTimestamp: Int64
        public let updatedSteps: [StoryStep]
        public let deletedIds: [String]

        enum CodingKeys: String, CodingKey { case serverTimestamp, updatedSteps, deletedIds }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            serverTimestamp = try container.decode(Int64.self, forKey: .serverTimestamp)
            updatedSteps = try container.decodeIfPresent([StoryStep].self, forKey: .updatedSteps) ?? []
            deletedIds = try container.decodeIfPresent([String].self, forKey: .deletedIds) ?? []
        }
    }

    public struct LinkCardDescriptionResponse: Decodable {
        public let storyStep: StoryStep?
        public let error: String?
    }

    /// Asks the backend to describe the page of a link card with the AI and to save the
    /// description in the card, like `DocumentsApi.describeLinkCard` of the Compose app. The
    /// backend is updated before this answers, so a sync from `requestTimestamp` on returns the
    /// described card.
    public func describeLinkCard(
        documentId: String,
        step: StoryStep,
        requestTimestamp: Int64
    ) async throws -> StoryStep {
        struct Body: Encodable {
            let storyStep: StoryStep
            let position: String
            let requestTimestamp: Int64
        }
        let response: LinkCardDescriptionResponse = try await client.send(
            .post,
            "api/docs/workspace/\(workspaceId)/document/\(documentId)/link-card/describe",
            body: Body(storyStep: step, position: step.position, requestTimestamp: requestTimestamp)
        )
        guard let described = response.storyStep else {
            throw APIError.badRequest(response.error ?? "The link could not be described")
        }
        return described
    }

    /// Sends the steps changed and deleted while editing, like `StoryStepSyncApi`.
    ///
    /// `document` is the document the steps belong to, sent as its metadata only (no content, no
    /// favorite, which is per user). The steps may reach the backend before the document does
    /// (they are sent as they are typed): the backend then makes it from this, in its folder,
    /// instead of at the top level. It never changes a document the backend already has; the
    /// metadata goes through `sendDocuments`, with its own timestamps. Mirrors
    /// `StoryStepSyncRequest.document` of the Compose apps.
    public func syncSteps(
        documentId: String,
        lastSyncTimestamp: Int64,
        requestTimestamp: Int64,
        changes: [StepChange],
        deletions: [String],
        document: WrDocument? = nil
    ) async throws -> StepSyncResponse {
        struct Body: Encodable {
            let documentId: String
            let workspaceId: String
            let lastSyncTimestamp: Int64
            let requestTimestamp: Int64
            let changes: [StepChange]
            let deletions: [String]
            let document: WrDocument?
        }
        let metadata = document.map { document -> WrDocument in
            var document = document
            document.content = []
            document.workspaceId = workspaceId
            document.isFavorite = false
            return document
        }
        return try await client.send(
            .post,
            "api/docs/workspace/\(workspaceId)/document/\(documentId)/steps/sync",
            body: Body(
                documentId: documentId,
                workspaceId: workspaceId,
                lastSyncTimestamp: lastSyncTimestamp,
                requestTimestamp: requestTimestamp,
                changes: changes,
                deletions: deletions,
                document: metadata
            )
        )
    }
}
