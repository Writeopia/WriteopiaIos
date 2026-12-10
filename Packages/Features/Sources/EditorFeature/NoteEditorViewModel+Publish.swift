import Foundation
import WrAI
import WrDocuments
import WrModels

extension NoteEditorViewModel {
    // MARK: - Publish

    /// Publishing is for premium users in the open space, as in the Compose app.
    public var canPublish: Bool { publishing != nil && isPremium }

    public var siteURL: URL { PublishingAPI.siteURL(documentId: documentId) }

    public func loadPublishState() async {
        guard canPublish, let publishing else { return }
        do {
            isPublished = try await publishing.isPublished(documentId: documentId)
        } catch {
            publishError = error.userMessage
        }
    }

    public func setPublished(_ published: Bool) async {
        guard canPublish, let publishing else { return }
        isPublishing = true
        defer { isPublishing = false }

        do {
            if published {
                try await publishing.publish(documentId: documentId)
            } else {
                try await publishing.unpublish(documentId: documentId)
            }
            isPublished = published
        } catch {
            publishError = error.userMessage
        }
    }

    public var isAiAvailable: Bool { aiClient != nil }

    /// The quick actions offered for each target, like the AI dialog of the Compose editor.
    /// They all work on existing text, so there is none for the cursor: the command tab is the
    /// way there.
    public static func commands(for mode: AiTargetMode) -> [AiCommand] {
        switch mode {
        case .document, .selectedLines: AiCommand.quickActions
        case .cursor: []
        }
    }

    /// Characters of the document sent with a free command. The backend cuts it further for
    /// the judge; a rewrite sends `DocumentRewrite.markdownLimit` at most.
    static let commandContextLimit = 24_000

    /// Runs a free `command` typed by the user, about the document and the lines selected
    /// right now, if any. The AI decides first (with Jev, on the backend) whether the command
    /// asks for new content, which streams in as an answer after the selection or at the end
    /// of the document, or changes the text the user has: the selected lines, replaced, or the
    /// document, rewritten. A skeleton stands in for the text meanwhile. An AI without a judge
    /// always adds.
    public func runAiCommand(_ command: String) {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let aiClient, !isAiRunning, !text.isEmpty, writeopiaManager.isEditable else { return }

        let manager = writeopiaManager
        let selectedLines = manager.selectedLines
        let request = AiCommandRequest(
            command: text,
            selectedText: manager.selectedLinesText,
            documentTitle: manager.title,
            documentText: String(manager.documentText.prefix(Self.commandContextLimit))
        )
        // New content goes after the selection, or at the end of the document: the command is
        // typed in its own field, so the cursor is not where the user is looking.
        let answerPosition = selectedLines.isEmpty ? manager.lastPosition : manager.selectedPositions.last

        isAiRunning = true
        aiTask = Task { [weak self] in
            // Adding never loses text, so it is what happens when the judge is unavailable.
            let intent = ((try? await aiClient.commandIntent(request)) ?? nil) ?? .add
            guard let self, !Task.isCancelled else {
                self?.isAiRunning = false
                return
            }

            switch intent {
            case .add:
                var addRequest = request
                addRequest.intent = .add
                let answerId = writeopiaManager.loadingAtPosition(answerPosition)
                await writeAnswer(aiClient.streamCommand(addRequest), answerId: answerId)
            case .replace where !selectedLines.isEmpty:
                await replaceSelectedLines(selectedLines, request: request, ai: aiClient)
            case .replace, .rewrite:
                await rewriteDocument(request, ai: aiClient)
            }
            isAiRunning = false
        }
    }

    /// Replaces `lines` by the answer of the AI about them. A skeleton stands in for them
    /// meanwhile; they come back as they were if the AI fails.
    private func replaceSelectedLines(_ lines: [StoryStep], request: AiCommandRequest, ai: AiStreaming) async {
        let manager = writeopiaManager
        let skeleton = StoryStep(type: .skeleton, text: request.selectedText, position: Rank.first)
        guard manager.beginAiRewrite(of: Set(lines.map(\.id)), with: [skeleton]) else { return }

        var replaceRequest = request
        replaceRequest.intent = .replace
        let (answer, error) = await collect(ai.streamCommand(replaceRequest))
        let steps = MarkdownSteps.parse(answer)

        if error != nil || steps.isEmpty {
            manager.updateAiRewrite(of: [skeleton.id], with: lines)
        } else {
            manager.updateAiRewrite(of: [skeleton.id], with: steps)
        }
    }

    /// Rewrites the document (or the part of it around the cursor that fits) with the answer
    /// of the AI, which gets it as Markdown and returns it whole. The lines take their new
    /// shape as the answer arrives; blocks the AI cannot write stay as they are.
    private func rewriteDocument(_ request: AiCommandRequest, ai: AiStreaming) async {
        let manager = writeopiaManager
        guard let rewrite = DocumentRewrite.build(manager.documentContent, cursorStepId: manager.currentTextStep?.step.id) else { return }

        var rewriteRequest = request
        rewriteRequest.intent = .rewrite
        rewriteRequest.selectedText = ""
        rewriteRequest.documentText = rewrite.markdown

        let skeleton = StoryStep(type: .skeleton, text: rewrite.originalText, position: Rank.first)
        let first = [skeleton] + rewrite.keptBlocksInOrder
        guard manager.beginAiRewrite(of: Set(rewrite.stepIds), with: first) else { return }
        var regionIds = Set(first.map(\.id))

        var answer = ""
        var failure: Error?
        do {
            for try await partial in ai.streamCommand(rewriteRequest) {
                answer = partial
                let parsed = rewrite.parse(answer)
                let next = parsed.steps + [skeleton] + parsed.pendingBlocks
                manager.updateAiRewrite(of: regionIds, with: next)
                regionIds = Set(next.map(\.id))
            }
        } catch {
            failure = error
        }

        let parsed = rewrite.parse(answer)
        if failure != nil || parsed.steps.isEmpty {
            // The document comes back as it was, so nothing is lost when the AI fails.
            manager.updateAiRewrite(of: regionIds, with: rewrite.originalSteps)
        } else {
            manager.updateAiRewrite(of: regionIds, with: parsed.steps + parsed.pendingBlocks)
        }
    }

    /// The whole answer of `stream`, and the error that ended it, if any.
    private func collect(_ stream: AsyncThrowingStream<String, Error>) async -> (String, Error?) {
        var answer = ""
        do {
            for try await partial in stream { answer = partial }
        } catch {
            return (answer, error)
        }
        return (answer, nil)
    }

    /// Sends the text of `mode` to the AI and streams the answer into the document, below the
    /// text it was based on. A loading step shows until the first part of the answer arrives.
    public func runAi(_ command: AiCommand, mode: AiTargetMode) {
        guard let aiClient else { return }

        let input: (text: String, position: String?)?
        switch mode {
        case .document:
            input = (writeopiaManager.documentText, writeopiaManager.lastPosition)
        case .cursor:
            input = writeopiaManager.currentTextStep.map { ($0.step.text ?? "", $0.position) }
        case .selectedLines:
            input = (writeopiaManager.selectedLinesText, writeopiaManager.selectedPositions.last)
        }

        guard let input, !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        streamAnswer(command, prompt: input.text, after: input.position)
    }

    /// Characters of the document sent as context of a section or of list suggestions, so the
    /// request fits in the on-device model.
    static let contextLimit = 4000

    /// Writes the content of the heading with `stepId` right below it, like the AI wand of the
    /// Compose app (`aiSection`).
    public func generateSection(stepId: String) {
        guard aiClient != nil, !isAiRunning,
              let heading = writeopiaManager.headingText(stepId: stepId),
              let position = writeopiaManager.position(of: stepId)
        else { return }

        let document = String(writeopiaManager.documentText.prefix(Self.contextLimit))
        let prompt = """
            Create a document section for a document.
            The document is:
            ```
            \(document)
            ```

            Use the language of the text. Do not add titles. Create content for this section: \(heading)
            """
        streamAnswer(.prompt, prompt: prompt, after: position)
    }

    /// Asks the AI for the next items of the list that ends with `stepId` and shows them as
    /// suggestions, like `generateSuggestionsList` of the SDK. Not streamed: the items show up
    /// together.
    public func suggestListItems(after stepId: String) {
        guard let aiClient, !isAiRunning, writeopiaManager.isEditable else { return }

        let context = String(writeopiaManager.documentText.prefix(Self.contextLimit))
        let prompt = "Generate a list of options. Start each options with a line break and \"-\". Generate at most 5 items. Use this context to generate the list: \(context)"

        suggestionTask?.cancel()
        // Shares `isAiRunning` with the answers, so only one AI request runs at a time.
        isAiRunning = true
        suggestionTask = Task { [weak self] in
            var answer = ""
            do {
                for try await partial in aiClient.stream(.prompt, prompt: prompt) {
                    answer = partial
                }
            } catch {
                self?.isAiRunning = false
                return
            }
            guard let self else { return }
            self.isAiRunning = false
            guard !Task.isCancelled else { return }
            let items = MarkdownSteps.listItems(answer, limit: 5)
            self.writeopiaManager.showAiSuggestions(items, after: stepId)
        }
    }

    public func acceptAiSuggestions() {
        writeopiaManager.acceptAiSuggestions()
    }

    public func dismissAiSuggestions() {
        suggestionTask?.cancel()
        writeopiaManager.dismissAiSuggestions()
    }

    /// Loads the model ahead of a request, e.g. when the AI dialog opens.
    public func prewarmAi() {
        aiClient?.prewarm()
    }

    /// Streams the answer of `prompt` into a new AI answer after `position`. A loading step
    /// shows until the first part of the answer arrives.
    private func streamAnswer(_ command: AiCommand, prompt: String, after position: String?) {
        guard let aiClient, !isAiRunning else { return }

        let answerId = writeopiaManager.loadingAtPosition(position)
        isAiRunning = true
        aiTask = Task { [weak self] in
            await self?.writeAnswer(aiClient.stream(command, prompt: prompt), answerId: answerId)
            self?.isAiRunning = false
        }
    }

    /// Writes the answer of `stream` into the loading step `answerId`, as it comes, which
    /// becomes the AI answer with the first part of it.
    private func writeAnswer(_ stream: AsyncThrowingStream<String, Error>, answerId: String) async {
        var receivedAnswer = false
        do {
            for try await answer in stream {
                receivedAnswer = true
                writeopiaManager.showAiAnswer(answer, stepId: answerId)
            }
            if !receivedAnswer {
                writeopiaManager.removeStep(stepId: answerId)
            }
        } catch is CancellationError {
            if !receivedAnswer { writeopiaManager.removeStep(stepId: answerId) }
        } catch let error as AiStreamError {
            writeopiaManager.showAiAnswer(String(localized: "Error. Message: \(error.message)"), stepId: answerId)
        } catch {
            writeopiaManager.showAiAnswer(String(localized: "Error. Message: \(error.userMessage)"), stepId: answerId)
        }
        writeopiaManager.aiAnswerFinished(stepId: answerId)
    }

    public func cancelAi() {
        aiTask?.cancel()
        suggestionTask?.cancel()
        writingAgent?.executor.cancel()
    }
}
