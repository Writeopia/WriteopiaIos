import Foundation
import Writeopia
import WriteopiaUI
import WrModels
import WrPersistenceCore

extension NoteEditorViewModel {
    // MARK: - Delete

    /// Deletes the document, like "Delete" of the Compose editor. Returns true when it's gone so
    /// the editor can close.
    public func deleteDocument() async -> Bool {
        pushTask?.cancel()
        aiTask?.cancel()
        do {
            try await repository.deleteDocument(id: documentId)
            isDeleted = true
            return true
        } catch {
            deleteError = error.userMessage
            return false
        }
    }

    // MARK: - Menu

    public var isLocked: Bool { !writeopiaManager.isEditable }

    /// Locks the document against edits, like "Lock document" in the Compose menu.
    public func toggleLock() {
        writeopiaManager.isEditable.toggle()
        if isLocked {
            writeopiaManager.clearLineSelection()
        }
        documentChanged()
    }

    /// Favorites the document, or removes it from the favorites. The state changes once saved.
    public func toggleFavorite() async {
        guard !isSavingFavorite else { return }
        isSavingFavorite = true
        defer { isSavingFavorite = false }

        let favorite = !isFavorite
        do {
            try await repository.setFavorite(ids: [documentId], favorite: favorite)
            isFavorite = favorite
            loadedDocument?.isFavorite = favorite
        } catch {
            menuActionError = error.userMessage
        }
    }

    /// The icon next to the title, like "Icon" in the Compose menu.
    public var documentIcon: IconInfo? { writeopiaManager.documentIcon }

    /// Puts `icon` next to the title, or takes it away when nil. Shown right away; the
    /// repository tells the sidebar and the lists, which show it too.
    public func changeIcon(_ icon: IconInfo?) async {
        let previous = documentIcon
        documentIconChanged(id: documentId, icon: icon)
        do {
            try await repository.updateDocumentIcon(id: documentId, icon: icon)
        } catch {
            documentIconChanged(id: documentId, icon: previous)
            menuActionError = error.userMessage
        }
    }

    /// The folder the document is in, where "Move to" starts.
    public var folderId: String { loadedDocument?.parentId ?? Folder.rootId }

    /// The folders "Move to" browses.
    var folderRepository: DocumentsRepository { repository }

    /// Moves the document into `folderId`, like "Move to" in the Compose menu.
    public func move(to folderId: String) async {
        guard folderId != self.folderId else { return }
        do {
            try await repository.moveDocument(id: documentId, toFolder: folderId)
            documentMoved(to: folderId)
        } catch {
            menuActionError = error.userMessage
        }
    }

    public var fontFamily: EditorFont { writeopiaManager.fontFamily }

    /// Changes the font of the editor. It's remembered for every document.
    public func changeFontFamily(_ font: EditorFont) {
        writeopiaManager.fontFamily = font
        defaults.set(font.rawValue, forKey: Self.fontKey)
    }

    /// The document as it is now in the editor.
    public var currentDocument: WrDocument {
        let base = loadedDocument ?? WrDocument(id: documentId, title: "", workspaceId: "")
        return WrDocument(
            id: base.id,
            title: writeopiaManager.title,
            workspaceId: base.workspaceId,
            content: writeopiaManager.documentContent,
            createdAt: base.createdAt,
            lastUpdatedAt: base.lastUpdatedAt,
            isFavorite: base.isFavorite,
            parentId: base.parentId,
            tagIds: tagIds
        )
    }

    /// JSON in the format the Compose app shares: the document wrapped in `{"data": ...}`.
    public func exportJson() throws -> String {
        struct Wrapper: Encodable { let data: WrDocument }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(Wrapper(data: currentDocument)), as: UTF8.self)
    }

    public func exportMarkdown() -> String {
        DocumentToMarkdown.parse(writeopiaManager.documentContent)
    }

    /// Writes an export to a temporary file named after the document, ready to be shared.
    public func exportFile(_ format: ExportFormat) throws -> URL {
        let content = switch format {
        case .json: try exportJson()
        case .markdown: exportMarkdown()
        }
        let name = Self.fileName(for: writeopiaManager.title)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(name).\(format.fileExtension)")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func fileName(for title: String) -> String {
        let cleaned = title
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined()
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "_")
        return cleaned.isEmpty ? "Untitled" : cleaned
    }
}
