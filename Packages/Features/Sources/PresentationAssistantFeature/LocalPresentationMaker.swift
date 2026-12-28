#if os(macOS)
import AppKit
import WrAI
import WrInterview
import WrLocalPresentations

/// The model running on this Mac. The browser shows the presentation while its slides are written.
final class LocalPresentationMaker: PresentationMaking {
    let ai = PresentationAi.local
    private let library: LocalPresentations
    /// Nil while no local model is set up.
    private let model: (any StructuredGenerating)?
    private let open: (URL) -> Void
    /// What the model understood, to know whether the person changed it.
    private var understood: PresentationBrief?
    /// The one that failed before it had any slide: trying again replaces it.
    private var failed: String?

    init(
        library: LocalPresentations,
        model: (any StructuredGenerating)?,
        open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.library = library
        self.model = model
        self.open = open
    }

    var setup: String? {
        model == nil ? String(localized: "Set up the local AI in Settings to create presentations on this Mac.") : nil
    }

    func prepare() async { await model?.prewarm() }

    func refusal(of answer: String, isFirst: Bool) -> String? {
        // The first one may be a whole text to present.
        let isTooLong = isFirst
            ? PresentationRequest(source: answer).isTooLong
            : answer.count > InterviewFlow<PresentationBrief>.maxAnswerLength
        return isTooLong ? String(localized: "This text is too long for the local AI. Shorten it.") : nil
    }

    func next(answers: [InterviewAnswer]) async throws -> InterviewTurn<PresentationBrief> {
        guard let model else { throw InterviewError(message: setup ?? "") }
        do {
            switch try await LocalPresentationInterview(ai: model).next(PresentationRequest(answers: answers)) {
            case .question(let question):
                return .question(question)
            case .conclusion(let request):
                let brief = PresentationBrief(title: request.title ?? "", brief: request.brief ?? "")
                understood = brief
                return .conclusion(brief)
            }
        } catch is URLError {
            throw InterviewError(message: String(localized: "The local AI can't be reached. Is Ollama running?"))
        } catch {
            throw InterviewError(message: String(localized: "The local AI couldn't answer. Please try again."))
        }
    }

    func make(
        _ brief: PresentationBrief,
        answers: [InterviewAnswer],
        folderId: String?,
        onStage: @escaping (String) -> Void
    ) async throws -> MadePresentation {
        guard let model else { throw InterviewError(message: setup ?? "") }
        if let failed { try? library.delete(failed) }
        failed = nil

        var request = PresentationRequest(answers: answers)
        request.title = brief.title
        request.brief = brief.brief
        request.isBriefChanged = brief.brief != understood?.brief
        onStage(String(localized: "Planning the presentation"))
        let id = try library.create(request, folderId: folderId ?? LocalPresentations.rootFolder, ai: model, open: open)
        try await waitForTheBrowser(id, onStage: onStage)
        return MadePresentation(
            id: id,
            title: brief.title,
            note: String(localized: "It is on this Mac, with your documents. The slides appear in the browser as they are written."),
            isOpen: true,
            link: { [library] in try? await library.url(for: id) }
        )
    }

    /// Until a browser shows it. When everything is written and none came, its page may have been
    /// closed: the wizard then offers to open it.
    private func waitForTheBrowser(_ id: String, onStage: (String) -> Void) async throws {
        var patience = 50
        var isOpening = false
        while !library.shown.contains(id) {
            if library[id]?.deck == nil {
                guard library.isWorking(on: id) else {
                    failed = id
                    throw InterviewError(message: library.failures[id] ?? String(localized: "The presentation was stopped."))
                }
            } else {
                if !isOpening { onStage(String(localized: "Opening the presentation in the browser")) }
                isOpening = true
                if !library.isWorking(on: id) { patience -= 1 }
                if patience == 0 { return }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
#endif
