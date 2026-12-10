import WrModels

extension NoteEditorViewModel {
    // MARK: - Selected lines

    /// Copies the selected lines, with their formatting, like `copySelection` of the Compose app.
    public func copySelectedLines(to pasteboard: LineClipboard) {
        let lines = writeopiaManager.selectedLines.filter { $0.text != nil }
        guard !lines.isEmpty else { return }
        pasteboard.copy(lines)
    }

    public func cutSelectedLines(to pasteboard: LineClipboard) {
        copySelectedLines(to: pasteboard)
        writeopiaManager.deleteSelectedLines()
    }

    /// Creates a document named after the last selected line and links it right below, like
    /// "Link to page" of the Compose selection menu. With `asCard`, the link is drawn as a card
    /// with the first lines of the new document ("Page card").
    public func linkSelectionToNewPage(asCard: Bool = false) async {
        guard writeopiaManager.isEditable, let last = writeopiaManager.selectedLines.last else { return }
        let title = (last.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let page = try await repository.createDocument(
                title: title.isEmpty ? "Untitled" : title,
                parentId: loadedDocument?.parentId ?? Folder.rootId
            )
            writeopiaManager.addDocumentLinkAfterSelection(documentId: page.id, title: page.displayTitle, asCard: asCard)
        } catch {
            linkError = error.userMessage
        }
    }
}
