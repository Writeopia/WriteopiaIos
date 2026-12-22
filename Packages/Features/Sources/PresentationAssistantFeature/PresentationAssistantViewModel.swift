import Foundation
import Observation
import WrInterview
import WrModels
import WrPresentations

/// What the presentation assistant shows.
public enum PresentationAssistantState: Equatable {
    /// A question waiting for an answer; the first is the app's own.
    case asking(InterviewQuestion, number: Int)
    case thinking
    /// The AI could not answer; `message` is its reason when it gave one.
    case failed(message: String?)
    /// The presentation the AI understood, to change and create.
    case ready(PresentationBrief)
    /// The cloud AI is making it; `stage` says what it is doing.
    case generating(PresentationBrief, stage: String)
    case generationFailed(PresentationBrief, message: String)
    case done(WebPresentation)
}

/// The presentation assistant, like `PresentationAssistantViewModel` of the Compose app: the
/// person explains the presentation they want, the AI asks what it still needs with the shared
/// question logic (`InterviewFlow`, like the workspace assistant), then sums it up as a title and
/// a brief, which the cloud AI turns into a presentation in `folderId`. Kept in memory
/// only: closing the screen forgets it.
@Observable
public final class PresentationAssistantViewModel {
    private let generator: any BriefPresentationGenerating
    private let folderId: String?
    private let firstQuestion: InterviewQuestion
    @ObservationIgnored private var flow: InterviewFlow<PresentationBrief>
    private var generation: Generation = .none
    /// Bumped when a generation is left, so what it answers later is dropped.
    @ObservationIgnored private var generationId = 0

    private enum Generation: Equatable {
        case none
        case running(PresentationBrief, stage: String)
        case failed(PresentationBrief, message: String)
        case done(WebPresentation)
    }

    public init(
        api: any PresentationInterviewAPI,
        generator: any BriefPresentationGenerating,
        folderId: String?,
        firstQuestion: InterviewQuestion = PresentationAssistantViewModel.defaultFirstQuestion,
        languages: @escaping () -> [String] = { Locale.preferredLanguages }
    ) {
        self.generator = generator
        self.folderId = folderId
        self.firstQuestion = firstQuestion
        flow = InterviewFlow(next: { answers in try await api.next(answers: answers, languages: languages()) })
        flow.start(firstQuestion)
    }

    /// The app's own first question, in the person's language, answered in words.
    public static var defaultFirstQuestion: InterviewQuestion {
        InterviewQuestion(text: String(localized: "How would you like your presentation? Explain it to me."), options: [])
    }

    public var state: PresentationAssistantState {
        switch generation {
        case let .running(brief, stage): return .generating(brief, stage: stage)
        case let .failed(brief, message): return .generationFailed(brief, message: message)
        case let .done(presentation): return .done(presentation)
        case .none: break
        }
        switch flow.step {
        case .idle: return .asking(firstQuestion, number: 1)
        case let .asking(question, number): return .asking(question, number: number)
        case .thinking: return .thinking
        case let .failed(message): return .failed(message: message)
        case let .concluded(brief): return .ready(brief)
        }
    }

    public func answer(_ text: String) async {
        await flow.answer(text)
    }

    public func retry() async {
        await flow.retry()
    }

    /// "Create presentation" with the title and brief as the person left them.
    public func create(_ edited: PresentationBrief) async {
        let brief = PresentationBrief(
            title: edited.title.trimmingCharacters(in: .whitespacesAndNewlines),
            brief: edited.brief.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard brief.isValid else { return }
        if case .running = generation { return }
        if case .concluded = flow.step { flow.updateResult(brief) }

        generationId += 1
        let id = generationId
        generation = .running(brief, stage: WebPresentationJob.stageText(""))
        do {
            let presentation = try await generator.generatePresentation(
                title: brief.title,
                brief: brief.brief,
                folderId: folderId
            ) { [weak self] status in
                guard let self, self.generationId == id else { return }
                self.generation = .running(brief, stage: WebPresentationJob.stageText(status))
            }
            guard generationId == id else { return }
            generation = .done(presentation)
        } catch {
            guard generationId == id, !(error is CancellationError) else { return }
            let message = (error as? WebPresentationError)?.message
                ?? String(localized: "Something went wrong. Please try again.")
            generation = .failed(brief, message: message)
        }
    }

    /// Where to open the presentation just made; nil when it can't be opened now (offline).
    func link(for presentation: WebPresentation) async -> URL? {
        guard let link = try? await generator.link(for: presentation) else { return nil }
        return URL(string: link)
    }

    /// Back to the first question, everything forgotten.
    public func startOver() {
        generationId += 1
        generation = .none
        flow.reset()
        flow.start(firstQuestion)
    }

    /// Stops following the generation; the backend goes on and the menu shows the result.
    public func leave() {
        generationId += 1
        flow.cancel()
    }
}

extension PresentationAssistantViewModel: Identifiable {}
