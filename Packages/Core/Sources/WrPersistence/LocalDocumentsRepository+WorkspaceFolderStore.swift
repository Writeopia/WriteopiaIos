import Foundation
import WrModels
import WrPersistenceCore

extension LocalDocumentsRepository: WorkspaceFolderStore {
    public func storeFromFile(_ folder: Folder) async throws {
        try store(folderFromFile(folder, workspaceId: workspaceId))
    }

    public func storeFromFile(_ document: WrDocument) async throws {
        try store(documentFromFile(document, workspaceId: workspaceId, lastSyncedAt: nil))
    }
}

/// The folder as read from a file, made part of this workspace and waiting for a sync.
package func folderFromFile(_ folder: Folder, workspaceId: String) -> Folder {
    Folder(
        id: folder.id,
        parentId: folder.parentId.isEmpty ? Folder.rootId : folder.parentId,
        title: folder.title,
        workspaceId: workspaceId,
        favorite: folder.favorite,
        itemCount: folder.itemCount,
        icon: folder.icon,
        createdAt: folder.createdAt,
        lastUpdatedAt: folder.lastUpdatedAt,
        lastSyncedAt: nil,
        deleted: false
    )
}

package func documentFromFile(_ document: WrDocument, workspaceId: String, lastSyncedAt: Int64?) -> WrDocument {
    var document = document
    document.workspaceId = workspaceId
    document.lastSyncedAt = lastSyncedAt
    document.deleted = false
    return document
}
