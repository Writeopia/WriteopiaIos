import WrModels

extension FolderItem {
    var title: String {
        switch self {
        case .folder(let folder): folder.title
        case .document(let document): document.title
        case .presentation(let presentation): presentation.title
        case .localPresentation(let presentation, _): presentation.title
        }
    }

    /// Epoch milliseconds, the way documents keep their dates.
    var createdAtMillis: Int64 {
        switch self {
        case .folder(let folder): folder.createdAt?.millis ?? 0
        case .document(let document): document.createdAt
        case .presentation(let presentation): presentation.createdAt
        case .localPresentation(let presentation, _): presentation.createdAt.millis
        }
    }

    var lastUpdatedAtMillis: Int64 {
        switch self {
        case .folder(let folder): folder.lastUpdatedAt?.millis ?? 0
        case .document(let document): document.lastUpdatedAt
        case .presentation(let presentation): presentation.updatedAt
        case .localPresentation(let presentation, _): presentation.updatedAt.millis
        }
    }
}

extension [FolderItem] {
    /// Folders and documents sorted together, like `sortedWithOrderBy` of the Compose app: the
    /// newest first for dates, alphabetically for names. Ties keep a fixed order by id.
    func sorted(by order: DocumentsOrder) -> [FolderItem] {
        sorted { first, second in
            switch order {
            case .updated where first.lastUpdatedAtMillis != second.lastUpdatedAtMillis:
                return first.lastUpdatedAtMillis > second.lastUpdatedAtMillis
            case .created where first.createdAtMillis != second.createdAtMillis:
                return first.createdAtMillis > second.createdAtMillis
            case .name:
                let comparison = first.title.localizedCaseInsensitiveCompare(second.title)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            default:
                break
            }
            return first.id < second.id
        }
    }
}

extension FolderItem {
    /// Rough height of the card in the staggered grid, to balance its columns.
    var estimatedStaggeredHeight: Int {
        switch self {
        case .folder, .presentation, .localPresentation: 100
        case .document(let document): 100 + min(document.preview.count, 400) / 2
        }
    }
}
