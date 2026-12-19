import Foundation

extension WorkspaceStructure {
    /// The structure without the folder at `path` (its index among the top-level folders, then
    /// among the folders of each parent), its subfolders and documents with it. A path that leads
    /// nowhere leaves the structure as it is.
    public func withoutFolder(_ path: [Int]) -> WorkspaceStructure {
        guard !path.isEmpty else { return self }
        var copy = self
        copy.folders = folders.without(path[...])
        return copy
    }

    /// The structure without the document at `index` in the folder at `folderPath` (empty: the
    /// documents outside any folder). A place that leads nowhere leaves the structure as it is.
    public func withoutDocument(folderPath: [Int], index: Int) -> WorkspaceStructure {
        var copy = self
        if folderPath.isEmpty {
            guard documents.indices.contains(index) else { return self }
            copy.documents.remove(at: index)
        } else {
            copy.folders = folders.withoutDocument(folderPath[...], index: index)
        }
        return copy
    }
}

private extension Array where Element == FolderTemplate {
    func without(_ path: ArraySlice<Int>) -> [FolderTemplate] {
        guard let at = path.first, indices.contains(at) else { return self }
        var copy = self
        if path.count == 1 {
            copy.remove(at: at)
        } else {
            copy[at].folders = self[at].folders.without(path.dropFirst())
        }
        return copy
    }

    func withoutDocument(_ path: ArraySlice<Int>, index: Int) -> [FolderTemplate] {
        guard let at = path.first, indices.contains(at) else { return self }
        var copy = self
        if path.count > 1 {
            copy[at].folders = self[at].folders.withoutDocument(path.dropFirst(), index: index)
        } else if self[at].documents.indices.contains(index) {
            copy[at].documents.remove(at: index)
        }
        return copy
    }
}
