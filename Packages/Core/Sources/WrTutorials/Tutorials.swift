import Foundation
import WrModels

/// The tutorial notes a new private space starts with, like the `tutorials` module of the
/// Compose app.
public enum Tutorials {
    /// The tutorial notes bundled with the app (`Resources/Tutorials`, the same JSON as the
    /// `tutorials` module of the Compose app), newest first so the welcome note leads the list.
    public static func documents(workspaceId: String) -> [WrDocument] {
        guard let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Tutorials") else { return [] }
        let decoder = JSONDecoder()
        let now = Date.nowMillis
        return urls
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url -> WrDocument? in
                guard let data = try? Data(contentsOf: url), let document = try? decoder.decode(WrDocument.self, from: data) else { return nil }
                return document
            }
            .enumerated()
            .map { index, document in
                var document = document
                document.workspaceId = workspaceId
                document.parentId = Folder.rootId
                document.createdAt = now - Int64(index)
                document.lastUpdatedAt = now - Int64(index)
                return document
            }
    }
}
