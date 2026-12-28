import Foundation

/// Where the presentations are among the documents.
public extension LocalPresentations {
    static let rootFolder = "root"

    /// The ones shown in a folder. At the top level, also those whose folder is in `missing`, so a
    /// deleted folder never hides them.
    func presentations(inFolder folderId: String, missing: Set<String>) -> [LocalPresentation] {
        presentations.filter { $0.folderId == folderId || (folderId == Self.rootFolder && missing.contains($0.folderId)) }
    }

    /// The folders of presentations that aren't there anymore.
    func missingFolders(exists: (String) async -> Bool) async -> Set<String> {
        var missing: Set<String> = []
        for id in Set(presentations.map(\.folderId)) where id != Self.rootFolder {
            if !(await exists(id)) { missing.insert(id) }
        }
        return missing
    }

    func move(_ ids: Set<String>, to folderId: String) {
        for id in ids { place(id) { $0.folderId = folderId } }
    }

    func setFavorite(_ favorite: Bool, _ ids: Set<String>) {
        for id in ids { place(id) { $0.favorite = favorite } }
    }
}
