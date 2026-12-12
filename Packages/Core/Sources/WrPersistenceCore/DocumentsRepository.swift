import Foundation
import WrModels
import WrNetwork

/// Source of folders and documents for a single workspace. The open space reads from the
/// backend and the private space from files on the device.
public protocol DocumentsRepository: AnyObject {
    func folderContents(folderId: String) async throws -> FolderContents
    func document(id: String) async throws -> WrDocument
    func search(query: String) async throws -> [WrDocument]
    /// What the search shows: the documents and the presentations, the latter without slides.
    func searchAll(query: String) async throws -> SearchResults
    func createFolder(title: String, parentId: String) async throws -> Folder
    func createDocument(title: String, parentId: String) async throws -> WrDocument
    func moveDocument(id: String, toFolder folderId: String) async throws
    func moveFolder(id: String, toFolder folderId: String) async throws
    /// Stores the document as it is now in the editor.
    func save(_ document: WrDocument) async throws
    func deleteDocument(id: String) async throws

    // Edition menu of a folder (Compose `EditFileDialog` and icon picker).

    /// The folder with `id`, or nil when it doesn't exist (or was deleted).
    func folder(id: String) async throws -> Folder?
    /// Stores a new title or icon of the folder, and sends it to the backend when there's one.
    @discardableResult
    func updateFolder(_ folder: Folder) async throws -> Folder
    /// Stores the icon of a document, chosen in the sidebar like the icon picker of the Compose
    /// app; nil removes it. It goes to the backend with the next sync of the document.
    func updateDocumentIcon(id: String, icon: IconInfo?) async throws

    // Selection menu of the documents list (Compose `NotesSelectionMenu`).

    /// Copies documents with new ids; folders are copied with what's inside them.
    func duplicate(ids: [String]) async throws
    /// Marks documents and folders as favorites, or removes them from the favorites.
    func setFavorite(ids: [String], favorite: Bool) async throws
    /// Deletes documents, and folders with everything inside them.
    func deleteItems(ids: [String]) async throws

    /// Every favorite folder and document of the workspace, wherever they are, for the
    /// "Favorites" screen of the Compose app.
    func favorites() async throws -> FolderContents

    // The tag catalogue of the workspace.

    /// The tags documents can carry, by name, without the deleted ones.
    func tags() async throws -> [DocumentTag]
    /// Stores a new or changed tag, and sends it to the backend when there's one.
    func saveTag(_ tag: DocumentTag) async throws
    /// The documents of the workspace carrying `tagId`, wherever they are, newest first.
    func documents(withTag tagId: String) async throws -> [WrDocument]
    /// Every folder and document of the workspace, for the documents graph.
    func allContents() async throws -> FolderContents
}

public enum MoveError: Error, Equatable {
    /// A folder can't be moved into itself or into one of its subfolders.
    case folderIntoItself

    public var userMessage: String {
        switch self {
        case .folderIntoItself: String(localized: "A folder can't be moved into itself.")
        }
    }
}

/// What the search of a workspace finds. Encoded like the backend's `SearchResponse`.
public struct SearchResults: Decodable, Sendable {
    public var documents: [WrDocument]

    public init(documents: [WrDocument] = []) {
        self.documents = documents
    }

    enum CodingKeys: String, CodingKey {
        case documents
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        documents = try container.decodeIfPresent([WrDocument].self, forKey: .documents) ?? []
    }

    /// `first` then `second` without repeating an id, like `mergeSearchItems` of the Compose app.
    /// For a document in both, the copy holding a step with the words of `query` wins wherever it
    /// came from: a document found by its title here and by its words on the backend shows the
    /// words it was found by.
    public static func merged(_ first: SearchResults, _ second: SearchResults, query: String) -> SearchResults {
        let terms = SearchTerms(query)
        // The steps that hold prose: message, check item, list item, code block. The title is
        // not a snippet (the searches match it on its own).
        let proseTypes: Set<Int> = [
            StoryType.text.number, StoryType.checkItem.number, StoryType.unorderedListItem.number, StoryType.codeBlock.number,
        ]
        func holdsTheWords(_ document: WrDocument) -> Bool {
            document.content.contains { step in proseTypes.contains(step.type.number) && step.text.map(terms.matches) == true }
        }

        var documents: [WrDocument] = []
        var indexById: [String: Int] = [:]
        for document in first.documents + second.documents {
            if let index = indexById[document.id] {
                if !holdsTheWords(documents[index]) && holdsTheWords(document) {
                    documents[index] = document
                }
            } else {
                indexById[document.id] = documents.count
                documents.append(document)
            }
        }

        return SearchResults(documents: documents)
    }
}

extension DocumentsRepository {
    /// Only the documents, for the repositories without presentations.
    public func searchAll(query: String) async throws -> SearchResults {
        SearchResults(documents: try await search(query: query))
    }

    // Sources without a catalogue of their own (editor previews and tests) have no tags.
    public func tags() async throws -> [DocumentTag] { [] }

    public func saveTag(_ tag: DocumentTag) async throws {}

    public func documents(withTag tagId: String) async throws -> [WrDocument] {
        try await allContents().documents.filter { $0.tagIds.contains(tagId) }
    }

    /// Walks the tree from the root. Stores with a database answer this with a query instead.
    public func allContents() async throws -> FolderContents {
        var result = FolderContents()
        var pending = [Folder.rootId]
        var visited: Set<String> = []
        while let folderId = pending.popLast() {
            guard visited.insert(folderId).inserted else { continue }
            let contents = try await folderContents(folderId: folderId)
            result.folders += contents.folders
            result.documents += contents.documents
            pending += contents.folders.map(\.id)
        }
        return result
    }

    // Sources without folders of their own (editor previews and tests) don't need to offer these.
    public func folder(id: String) async throws -> Folder? { nil }

    @discardableResult
    public func updateFolder(_ folder: Folder) async throws -> Folder { throw APIError.notFound }

    public func updateDocumentIcon(id: String, icon: IconInfo?) async throws { throw APIError.notFound }

    /// The folders from the root down to `folderId`, the folder included. Empty for the root.
    public func folderPath(to folderId: String) async throws -> [Folder] {
        var path: [Folder] = []
        var current = folderId
        var visited: Set<String> = []
        while current != Folder.rootId, visited.insert(current).inserted, let folder = try await folder(id: current) {
            path.insert(folder, at: 0)
            current = folder.parentId
        }
        return path
    }

    /// Walks the tree from the root and keeps the favorites. Stores with a database answer
    /// this with a query instead.
    public func favorites() async throws -> FolderContents {
        var result = FolderContents()
        var pending = [Folder.rootId]
        var visited: Set<String> = []
        var seen: Set<String> = []
        while let folderId = pending.first {
            pending.removeFirst()
            guard visited.insert(folderId).inserted else { continue }
            let contents = try await folderContents(folderId: folderId)
            result.folders += contents.folders.filter { $0.favorite && seen.insert($0.id).inserted }
            result.documents += contents.documents.filter { $0.isFavorite && seen.insert($0.id).inserted }
            pending += contents.folders.map(\.id)
        }
        return result
    }

    /// A new document is stored with its title as the first step, like the Compose editor does.
    package func newDocument(title: String, parentId: String, workspaceId: String) -> WrDocument {
        WrDocument(
            id: UUID().uuidString,
            title: title,
            workspaceId: workspaceId,
            content: [StoryStep(type: .title, text: title, position: Rank.first)],
            parentId: parentId
        )
    }
}
