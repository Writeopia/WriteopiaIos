import WrModels

public enum DocumentsRoute: Hashable {
    case folder(Folder)
    /// A document; with `searchQuery`, the words it was found by, which the editor opens
    /// highlighted (the global search found it by its content).
    case document(id: String, title: String, searchQuery: String? = nil)
    /// Every favorite of the workspace, like "Favorites" of the Compose side menu.
    case favorites
    /// The documents of the workspace carrying the tag, shown like a folder.
    case tag(DocumentTag)
    /// The force graph of the workspace, grouped by folders or by tags.
    case graph
}

/// A document to show, and how its screen opens the documents it links to: a feature that
/// shows documents gets one and asks the app for the screen, so it doesn't build the editor.
public struct DocumentDestination {
    public let id: String
    public let title: String
    /// The words the document was found by, which the editor opens highlighted.
    public let searchQuery: String?
    /// Shows `route` on top, in the navigation the document is in.
    public let push: (DocumentsRoute) -> Void

    public init(id: String, title: String, searchQuery: String? = nil, push: @escaping (DocumentsRoute) -> Void) {
        self.id = id
        self.title = title
        self.searchQuery = searchQuery
        self.push = push
    }
}
