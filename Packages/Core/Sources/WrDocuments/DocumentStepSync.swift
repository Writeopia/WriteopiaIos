import Foundation
import WrModels
import WrPersistence

// MARK: - Step sync

/// Syncs documents with the backend one step at a time. Mirrors `DocumentSyncService` of the
/// Compose app, so the two apps never disagree about a document: a document is never
/// replaced whole on either side.
///
/// Sending, in this order:
/// 1. `sendDeletedSteps`: the steps deleted here go first, as ids only, for the whole
///    workspace. The backend deletes them and keeps the tombstones for the other devices;
///    once it has them, they are dropped here.
/// 2. `syncDocuments`: for each document changed here, the steps edited since it was last
///    sent (the backend keeps the newer copy of each step), then the metadata of all of them
///    in one request. Only then are they stamped as synced, at the time taken before the
///    send: whatever was edited meanwhile is still newer than that and goes with the next sync.
///
/// Receiving:
/// 3. `receiveDeletedSteps`: the steps deleted on other devices since the last time.
/// 4. `mergeReceived`: the steps changed on other devices, merged step by step; a step
///    deleted here is never written back.
/// A deletion or move made on some device, as the backend records it.
public struct SyncEvent: Decodable, Equatable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        case deleteDocument = "DELETE_DOCUMENT"
        case deleteFolder = "DELETE_FOLDER"
        case moveDocument = "MOVE_DOCUMENT"
        case moveFolder = "MOVE_FOLDER"
    }

    public let id: String
    public let eventType: String
    public let entityId: String
    public let oldParentId: String?
    public let newParentId: String?
    public let createdAt: Int64

    public init(id: String, eventType: String, entityId: String, oldParentId: String? = nil, newParentId: String? = nil, createdAt: Int64) {
        self.id = id
        self.eventType = eventType
        self.entityId = entityId
        self.oldParentId = oldParentId
        self.newParentId = newParentId
        self.createdAt = createdAt
    }

    /// Nil for an event this version doesn't know, which is skipped.
    public var kind: Kind? { Kind(rawValue: eventType) }
}

/// The events since the last time, with the backend's time to continue from.
public struct SyncEventsDiff: Decodable, Equatable, Sendable {
    public let events: [SyncEvent]
    public let serverTimestamp: Int64

    public init(events: [SyncEvent], serverTimestamp: Int64) {
        self.events = events
        self.serverTimestamp = serverTimestamp
    }
}

/// What a screen brings in sync with the backend when it opens: the folder it shows, or the
/// whole workspace. Sending is the same either way; only what is received differs. Mirrors
/// `SyncScope` of the Compose app.
public enum SyncScope: Sendable {
    case folder
    case workspace
}

public final class DocumentStepSync {
    /// Steps per request: keeps the payload small and the request reliable.
    static let stepsPerBatch = 50
    /// Ids per deletion request.
    static let tombstonesPerBatch = 500

    private let local: LocalDocumentsRepository
    private let api: SyncAPI

    public init(local: LocalDocumentsRepository, api: SyncAPI) {
        self.local = local
        self.api = api
    }

    /// Sends the deletions pending in the workspace, in batches, forgetting the ones the
    /// backend accepted, and returns their ids: a listing fetched before they went may still
    /// carry the steps. Throws when some could not be sent; they stay pending.
    @discardableResult
    public func sendDeletedSteps() async throws -> Set<String> {
        let tombstones = try local.storedStepTombstones()
        guard !tombstones.isEmpty else { return [] }

        for start in stride(from: 0, to: tombstones.count, by: Self.tombstonesPerBatch) {
            let batch = Array(tombstones[start..<min(start + Self.tombstonesPerBatch, tombstones.count)])
            try await api.deleteSteps(batch)
            try local.deleteStepTombstones(batch.map(\.stepId))
        }
        return Set(tombstones.map(\.stepId))
    }

    /// Sends the documents changed here. For each one its edited steps go first, one request
    /// per batch; then the metadata of all of them (title, folder, icon, tags) goes in one
    /// request, without content; only then are they stamped as synced, at the time taken
    /// before anything was sent, so an edit made meanwhile is still newer and goes next time.
    /// Nothing is stamped while the metadata is not on the backend: a rename or a move would
    /// be lost otherwise, and steps sent again are harmless (the backend keeps the newer copy).
    ///
    /// A document whose steps could not be sent is left out, to be tried again next time.
    /// Throws when the metadata could not be sent.
    ///
    /// - Returns: the documents now in sync.
    @discardableResult
    public func syncDocuments(_ documents: [WrDocument]) async throws -> [WrDocument] {
        guard !documents.isEmpty else { return [] }

        // The time of the send. Every step edited after it is newer than the stamp below.
        let sentAt = Date.nowMillis
        var toSend: [WrDocument] = []
        var sentSteps: [String: [StoryStep]] = [:]
        for document in documents {
            guard let steps = try? await sendSteps(of: document, requestTimestamp: sentAt) else { continue }
            toSend.append(document)
            sentSteps[document.id] = steps
        }
        guard !toSend.isEmpty else { return [] }

        try await api.sendDocuments(toSend.map(Self.withoutContent))

        for document in toSend {
            try stampSent(document, steps: sentSteps[document.id] ?? [], at: sentAt)
        }
        return toSend
    }

    /// The document's metadata alone: its steps travel through the step sync.
    private static func withoutContent(_ document: WrDocument) -> WrDocument {
        var document = document
        document.content = []
        return document
    }

    /// Sends the steps of the document edited since it was last sent, in batches, with
    /// `requestTimestamp` as their edit time on the backend. Returns the steps sent (none when
    /// the document was already in sync); throws when the backend could not be reached.
    private func sendSteps(of document: WrDocument, requestTimestamp: Int64) async throws -> [StoryStep] {
        let lastSync = document.lastSyncedAt ?? 0
        let outdated = Self.outdatedSteps(of: document, lastSync: lastSync)
        guard !outdated.isEmpty else { return [] }

        var currentSync = lastSync

        for (index, start) in stride(from: 0, to: outdated.count, by: Self.stepsPerBatch).enumerated() {
            let batch = Array(outdated[start..<min(start + Self.stepsPerBatch, outdated.count)])
            let response = try await api.syncSteps(
                documentId: document.id,
                lastSyncTimestamp: currentSync,
                requestTimestamp: requestTimestamp,
                changes: batch.map { SyncAPI.StepChange(storyStep: $0, position: $0.position) },
                deletions: [],
                // When the backend doesn't have the document yet, it makes it from this.
                document: document
            )
            // What the backend had that this device didn't; once, the first answer has it all.
            if index == 0 { try applyServerUpdates(response, to: document) }
            currentSync = response.serverTimestamp
        }

        return outdated
    }

    /// What `receiveDeletedSteps` brought: the ids, and where the next request starts from.
    public struct ReceivedDeletions {
        public let stepIds: Set<String>
        /// The backend's time before it looked, in its own clock.
        public let serverTimestamp: Int64
    }

    /// Removes the steps deleted on other devices after `since` and returns their ids, so a
    /// listing fetched before the deletions doesn't bring them back, with the backend's time
    /// to ask from next (its clock, not this device's: a deletion made while the clocks
    /// disagree would be skipped for good otherwise). No tombstone is kept for them: the
    /// backend has one.
    @discardableResult
    public func receiveDeletedSteps(since: Int64) async throws -> ReceivedDeletions {
        let response = try await api.deletedSteps(since: since)
        if !response.stepIds.isEmpty { try local.deleteSteps(ids: response.stepIds) }
        return ReceivedDeletions(stepIds: Set(response.stepIds), serverTimestamp: response.serverTimestamp)
    }

    /// Merges a document received from the backend into the local copy, step by step: a step
    /// only there is added, a step newer there replaces the local one, the rest stays. The
    /// steps deleted here and not yet sent are left out, like the ones in `excluding` (deleted
    /// elsewhere, just learned of). A document deleted here is not brought back.
    ///
    /// - Returns: the document as stored when something was written, nil otherwise.
    @discardableResult
    public func mergeReceived(_ received: WrDocument, excluding: Set<String> = []) throws -> WrDocument? {
        let local = try local.storedDocument(id: received.id)
        if local?.deleted == true { return nil }

        let tombstoned = try self.local.tombstonedIds(among: received.content.map(\.id))
        var incoming = received
        incoming.content.removeAll { tombstoned.contains($0.id) || excluding.contains($0.id) }

        guard let local else {
            try self.local.store(incoming)
            return incoming
        }

        guard let merged = DocumentMerger.merge(local: local, remote: incoming) else { return nil }
        let localById = Dictionary(local.content.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The merger hands back the local copy when it keeps it, so the rest came from the backend.
        let stepsToWrite = merged.content.filter { localById[$0.id] != $0 }
        let tagsChanged = merged.tagIds != local.tagIds
        let backendIsNewer = incoming.lastUpdatedAt > local.lastUpdatedAt

        if stepsToWrite.isEmpty, !tagsChanged, !backendIsNewer { return nil }

        var stored = merged
        // The favorite is per user and comes apart (`applyFavorites`): what the listing carries
        // is not this user's, so the local mark stays whichever copy is newer.
        stored.isFavorite = local.isFavorite
        if local.isOutdated {
            // Still to be sent: it keeps looking outdated, with its own timestamps.
            stored.lastUpdatedAt = local.lastUpdatedAt
            stored.lastSyncedAt = local.lastSyncedAt
        } else {
            // Nothing pending here: in sync with what was just received.
            stored.lastSyncedAt = Date.nowMillis
        }

        try self.local.storeMetadata(stored)
        if !stepsToWrite.isEmpty { try self.local.storeSteps(stepsToWrite, documentId: stored.id) }
        return stored
    }

    /// The steps edited since the document was last sent, by position; everything when it was
    /// never sent.
    static func outdatedSteps(of document: WrDocument, lastSync: Int64) -> [StoryStep] {
        document.content
            .filter { lastSync == 0 || ($0.lastUpdatedAt ?? 0) > lastSync }
            .sorted { $0.position < $1.position }
    }

    /// What the backend answered with: its deletions, then its steps newer than the local ones.
    private func applyServerUpdates(_ response: SyncAPI.StepSyncResponse, to document: WrDocument) throws {
        if !response.deletedIds.isEmpty { try local.deleteSteps(ids: response.deletedIds) }
        guard !response.updatedSteps.isEmpty else { return }

        let localById = Dictionary(document.content.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newer = response.updatedSteps.filter { serverStep in
            guard let localStep = localById[serverStep.id] else { return true }
            return (serverStep.lastUpdatedAt ?? 0) > (localStep.lastUpdatedAt ?? .max)
        }
        if !newer.isEmpty { try local.storeSteps(newer, documentId: document.id) }
    }

    /// The document is in sync as of `sentAt`: that goes on the document, and on the steps
    /// sent, so they are no longer newer than it. A step edited since keeps its newer time.
    /// The copy sent is covered even when its change time is a millisecond ahead (a move
    /// right after a sync is stamped that way); the stamp never goes back in time.
    private func stampSent(_ document: WrDocument, steps sent: [StoryStep], at sentAt: Int64) throws {
        guard var current = try local.storedDocument(id: document.id) else { return }
        let coveredUntil = current.lastUpdatedAt <= document.lastUpdatedAt ? max(sentAt, current.lastUpdatedAt) : sentAt
        current.lastSyncedAt = max(current.lastSyncedAt ?? coveredUntil, coveredUntil)
        try local.storeMetadata(current)

        let sentTimes = Dictionary(sent.map { ($0.id, $0.lastUpdatedAt) }, uniquingKeysWith: { first, _ in first })
        let stamped = current.content
            .filter { step in sentTimes[step.id].map { $0 == step.lastUpdatedAt } ?? false }
            .map { step -> StoryStep in
                var step = step
                step.lastUpdatedAt = sentAt
                return step
            }
        if !stamped.isEmpty { try local.storeSteps(stamped, documentId: document.id) }
    }
}
