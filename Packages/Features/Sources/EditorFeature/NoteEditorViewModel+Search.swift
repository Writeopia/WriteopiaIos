import WrModels

extension NoteEditorViewModel {
    // MARK: - Link cards

    /// Asks the backend to describe the page of a link card that was just pasted. The card is
    /// already in the editor; this only fills in its description. The pending edits go first,
    /// so the backend has the card, and the described card comes back through the sync.
    func describeLinkCard(_ card: StoryStep) {
        guard let linkDescribing, !isDeleted else {
            writeopiaManager.linkCardDescriptionFailed(stepId: card.id)
            return
        }

        linkCardTasks[card.id]?.cancel()
        linkCardTasks[card.id] = Task { [weak self] in
            guard let self else { return }
            defer { linkCardTasks[card.id] = nil }
            await flush()
            do {
                let described = try await linkDescribing.describeLinkCard(documentId: documentId, step: card)
                guard !Task.isCancelled, let description = described.text, !description.isEmpty else {
                    writeopiaManager.linkCardDescriptionFailed(stepId: card.id)
                    return
                }
                writeopiaManager.linkCardDescribed(stepId: card.id, description: description)
                documentChanged()
            } catch {
                writeopiaManager.linkCardDescriptionFailed(stepId: card.id)
            }
        }
    }

    /// The sidebar gave the document another icon while it's open: it shows by the title now.
    public func documentIconChanged(id: String, icon: IconInfo?) {
        guard id == documentId else { return }
        loadedDocument?.icon = icon
        writeopiaManager.documentIcon = icon
    }

    // MARK: - Search in the document

    /// The words typed in the find bar; the matches follow every change.
    public var searchText: String {
        get { writeopiaManager.searchQuery }
        set { writeopiaManager.search(newValue) }
    }

    public var searchResultCount: Int { writeopiaManager.searchMatches.count }

    public var searchResultIndex: Int { writeopiaManager.currentSearchIndex }

    /// Opens the find bar, searching `query` right away when given (the words the global search
    /// found the document by); otherwise with what was typed before, if anything.
    public func showSearch(query: String? = nil) {
        isSearchVisible = true
        if let query { writeopiaManager.search(query) }
    }

    /// Closes the find bar and removes the highlights.
    public func hideSearch() {
        isSearchVisible = false
        writeopiaManager.clearSearch()
    }

    public func nextSearchResult() { writeopiaManager.nextSearchResult() }

    public func previousSearchResult() { writeopiaManager.previousSearchResult() }
}
