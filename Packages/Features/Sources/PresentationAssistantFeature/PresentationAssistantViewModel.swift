import Foundation
import Observation
import WrAI
import WrInterview
import WrLocalPresentations
import WrModels
import WrPresentations

/// What the presentation assistant shows.
public enum PresentationAssistantState: Equatable {
    /// The AI needs something first.
    case setup(String)
    /// A question waiting for an answer; the first is the app's own.
    case asking(InterviewQuestion, number: Int)
    case thinking
    /// The AI could not answer; `message` is its reason when it gave one.
    case failed(message: String?)
    /// The presentation the AI understood, to change and create.
    case ready(PresentationBrief)
    /// The AI is making it; `stage` says what it is doing.
    case generating(PresentationBrief, stage: String)
    case generationFailed(PresentationBrief, message: String)
    case done(MadePresentation)
}

/// The presentation assistant, like `PresentationAssistantViewModel` of the Compose app: the
/// person explains the presentation they want, the AI asks what it still needs with the shared
/// question logic (`InterviewFlow`, like the workspace assistant), then sums it up as a title and
/// a brief, which the AI turns into a presentation in `folderId`. `ai` is the cloud or the one on
/// this Mac; every step is the same for both. Kept in memory
/// only: closing the screen forgets it.
@Observable
public final class PresentationAssistantViewModel {
    private let makers: [any PresentationMaking]
    private var maker: any PresentationMaking
    @ObservationIgnored private let defaults: UserDefaults
    private let folderId: String?
    private let firstQuestion: InterviewQuestion
    /// The answers are checked in `refusal(of:)`: how long they may be depends on the AI.
    @ObservationIgnored private lazy var flow = makeFlow()
    private var generation: Generation = .none
    /// Bumped when a generation is left, so what it answers later is dropped.
    @ObservationIgnored private var generationId = 0

    private enum Generation: Equatable {
        case none
        case running(PresentationBrief, stage: String)
        case failed(PresentationBrief, message: String)
        case done(MadePresentation)
    }

    public convenience init(
        api: any PresentationInterviewAPI,
        generator: any BriefPresentationGenerating,
        folderId: String?,
        firstQuestion: InterviewQuestion = PresentationAssistantViewModel.defaultFirstQuestion,
        languages: @escaping () -> [String] = { Locale.preferredLanguages }
    ) {
        self.init(
            maker: CloudPresentationMaker(interview: api, generator: generator, languages: languages),
            folderId: folderId, firstQuestion: firstQuestion
        )
    }

    /// Starts with the AI picked last time, when it is one of `others` or `maker`.
    init(
        maker: any PresentationMaking,
        others: [any PresentationMaking] = [],
        folderId: String?,
        firstQuestion: InterviewQuestion = PresentationAssistantViewModel.defaultFirstQuestion,
        defaults: UserDefaults = .standard
    ) {
        makers = [maker] + others
        self.maker = makers.first { $0.ai.rawValue == defaults.string(forKey: Self.aiKey) } ?? maker
        self.defaults = defaults
        self.folderId = folderId
        self.firstQuestion = firstQuestion
        flow.start(firstQuestion)
    }

    /// The wizard with what can make a presentation here; nil when nothing can. A Mac without a
    /// local model is offered only when there is no cloud, to say how to set it up.
    public convenience init?(
        cloud: PresentationAssistantDependencies?,
        library: LocalPresentations?,
        localAi: (any StructuredGenerating)?,
        folderId: String?
    ) {
        var makers: [any PresentationMaking] = []
        if let cloud { makers.append(CloudPresentationMaker(interview: cloud.interview, generator: cloud.generator)) }
        #if os(macOS)
        if let library, localAi != nil || cloud == nil {
            makers.append(LocalPresentationMaker(library: library, model: localAi))
        }
        #endif
        guard let first = makers.first else { return nil }
        self.init(maker: first, others: Array(makers.dropFirst()), folderId: folderId)
    }

    private static let aiKey = "presentations.ai"

    private func makeFlow() -> InterviewFlow<PresentationBrief> {
        InterviewFlow(maxLength: .max, next: { [weak self] answers in
            guard let maker = self?.maker else { throw CancellationError() }
            return try await maker.next(answers: answers)
        })
    }

    // MARK: - The AI

    var ais: [PresentationAi] { makers.map(\.ai) }

    /// Changes only before the first answer; remembered for the next presentation.
    var ai: PresentationAi {
        get { maker.ai }
        set {
            guard !hasStarted, let picked = makers.first(where: { $0.ai == newValue }) else { return }
            maker = picked
            defaults.set(newValue.rawValue, forKey: Self.aiKey)
        }
    }

    /// The first question was answered.
    var hasStarted: Bool {
        switch state {
        case .setup, .asking(_, number: 1): false
        default: true
        }
    }

    func prepare() async { await maker.prepare() }

    /// Why the AI can't take this answer; nil when it can.
    func refusal(of answer: String) -> String? { maker.refusal(of: answer, isFirst: !hasStarted) }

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
        if let setup = maker.setup { return .setup(setup) }
        switch flow.step {
        case .idle: return .asking(firstQuestion, number: 1)
        case let .asking(question, number): return .asking(question, number: number)
        case .thinking: return .thinking
        case let .failed(message): return .failed(message: message)
        case let .concluded(brief): return .ready(brief)
        }
    }

    public func answer(_ text: String) async {
        guard refusal(of: text) == nil else { return }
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
        generation = .running(brief, stage: "")
        do {
            let presentation = try await maker.make(brief, answers: flow.progress.answers, folderId: folderId) { [weak self] stage in
                guard let self, self.generationId == id else { return }
                self.generation = .running(brief, stage: stage)
            }
            guard generationId == id else { return }
            generation = .done(presentation)
        } catch {
            guard generationId == id, !(error is CancellationError) else { return }
            let message = (error as? WebPresentationError)?.message
                ?? (error as? InterviewError)?.message
                ?? String(localized: "Something went wrong. Please try again.")
            generation = .failed(brief, message: message)
        }
    }

    /// Back to the first question, everything forgotten.
    public func startOver() {
        generationId += 1
        generation = .none
        flow.reset()
        flow.start(firstQuestion)
    }

    /// Stops following the generation; it goes on and the menu shows the result.
    public func leave() {
        generationId += 1
        flow.cancel()
    }
}

extension PresentationAssistantViewModel: Identifiable {}
