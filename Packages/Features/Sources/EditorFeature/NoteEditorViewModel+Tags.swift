import WriteopiaUI
import WritingAgentFeature
import WrModels

extension NoteEditorViewModel {
    // MARK: - Tags

    /// The tags of the document with their names and explanations.
    public var documentTags: [DocumentTag] {
        workspaceTags.filter { tagIds.contains($0.id) }
    }

    /// True when the cloud AI can make up a tag: the writing agent of an online workspace.
    public var canSuggestTagWithAi: Bool { tagAgent != nil }

    public func reloadTags() async {
        workspaceTags = (try? await repository.tags()) ?? []
    }

    public func addTag(id: String) {
        guard !isLocked, !id.isEmpty, !tagIds.contains(id) else { return }
        tagIds.append(id)
        documentChanged()
    }

    public func removeTag(id: String) {
        guard !isLocked, tagIds.contains(id) else { return }
        tagIds.removeAll { $0 == id }
        documentChanged()
    }

    /// Makes a tag in the catalogue and adds it to the document.
    @discardableResult
    public func createTag(name: String, description: String) async throws -> DocumentTag {
        let tag = DocumentTag(
            workspaceId: loadedDocument?.workspaceId ?? "",
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        try await repository.saveTag(tag)
        workspaceTags = (workspaceTags + [tag]).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        addTag(id: tag.id)
        return tag
    }

    /// Asks the cloud AI for a tag: a name and an explanation for the user to edit and confirm.
    public func suggestTagWithAi() async throws -> (name: String, description: String) {
        guard let tagAgent else { throw WritingAgentError.noAi }
        let answer = try await tagAgent.createTag(
            TagCreateRequest(
                documentTitle: title,
                documentText: String(writeopiaManager.documentTextWithTitle.prefix(WritingAgentController.documentTextLimit)),
                existingTagNames: workspaceTags.map(\.name)
            )
        )
        guard answer.error == nil, !answer.name.isEmpty else { throw WritingAgentError.emptyAnswer }
        return (answer.name, answer.description)
    }

    /// The writing agent added tags (new ones included): the document carries them from now on.
    func tagsAdded(_ ids: [String]) {
        for id in ids where !tagIds.contains(id) {
            tagIds.append(id)
        }
        documentChanged()
        Task { await reloadTags() }
    }

    /// The editor is closing: nothing is asked or applied anymore.
    public func editorClosed() {
        cancelAi()
        writingAgent?.stop()
    }
}

/// Claude Code tags the document through its view model, like the tag menu of the editor.
extension NoteEditorViewModel: LiveTagger {
    public var documentTagIds: [String] { tagIds }
}
