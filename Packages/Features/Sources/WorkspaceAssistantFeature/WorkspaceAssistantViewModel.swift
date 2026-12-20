import Foundation
import Observation
import WrInterview

/// What the assistant screen shows.
public enum WorkspaceAssistantState: Equatable {
    /// The saved interview is being read.
    case loading
    /// "Hi, let's create your workspace": Create or Skip.
    case welcome
    /// A question waiting for an answer; `number` counts from 1.
    case asking(InterviewQuestion, number: Int)
    /// The AI is deciding what comes next.
    case thinking
    /// The AI could not answer: try again or skip.
    case failed
    /// The workspace the AI proposes (its folders and templates), to name and create.
    case proposal(Proposal)

    public struct Proposal: Equatable {
        public var structure: WorkspaceStructure
        public var suggestedName: String
        public var isCreating = false
        public var createFailed = false
    }
}

/// How the person left the assistant.
public enum WorkspaceAssistantExit: Equatable {
    case skipped
    case created
}

/// What the workspace interview concludes with: the folders and templates, and the name the AI
/// suggests.
public struct WorkspaceProposal: Equatable, Sendable {
    public var structure: WorkspaceStructure
    public var workspaceName: String?
}

/// The workspace interview, like `WorkspaceAssistantViewModel` of the Compose app, over the shared
/// question logic (`InterviewFlow` of WrInterview). The first question is the app's own
/// (translated, no wait); every answer is saved, then the cloud AI asks the next question or sums
/// up. Everything is saved on the device after each change, so an interview left half way resumes
/// where it was. The AI ends with the workspace it proposes; `create(name:)` makes it with that
/// structure.
@Observable
public final class WorkspaceAssistantViewModel {
    public static let minNameLength = 3
    public static let maxNameLength = 30

    public private(set) var exit: WorkspaceAssistantExit?

    private let store: any WorkspaceInterviewStore
    private let api: any WorkspaceInterviewAPI
    private let userId: () -> String
    private let languages: () -> [String]
    private let now: () -> Date

    private var loaded = false
    private var isCreating = false
    private var createFailed = false
    /// The interview as saved on the device.
    @ObservationIgnored private var interview = WorkspaceInterviewState()
    @ObservationIgnored private var flow: InterviewFlow<WorkspaceProposal>!

    public init(
        store: any WorkspaceInterviewStore,
        api: any WorkspaceInterviewAPI,
        userId: @escaping () -> String,
        languages: @escaping () -> [String] = { Locale.preferredLanguages },
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.api = api
        self.userId = userId
        self.languages = languages
        self.now = now
        flow = InterviewFlow(
            next: { [api, languages] answers in
                let response = try await api.next(answers: answers, languages: languages())
                if let structure = response.structure {
                    return .conclusion(WorkspaceProposal(structure: structure, workspaceName: response.workspaceName))
                }
                guard let question = response.question else {
                    throw WorkspaceInterviewError(message: response.error ?? "Workspace interview failed")
                }
                return .question(InterviewQuestion(text: question, options: response.options))
            },
            onProgress: { [weak self] progress in self?.saveProgress(progress) }
        )
    }

    public var state: WorkspaceAssistantState {
        guard loaded else { return .loading }
        switch flow.step {
        case .idle: return .welcome
        case let .asking(question, number): return .asking(question, number: number)
        case .thinking: return .thinking
        case .failed: return .failed
        case let .concluded(proposal):
            return .proposal(.init(
                structure: proposal.structure,
                suggestedName: proposal.workspaceName ?? "",
                isCreating: isCreating,
                createFailed: createFailed
            ))
        }
    }

    public static func isValidName(_ name: String) -> Bool {
        (minNameLength...maxNameLength).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    /// Reads the saved interview: one left half way resumes, else the welcome.
    public func load() async {
        guard !loaded else { return }
        loaded = true
        guard let saved = store.load(userId: userId()), saved.status == .inProgress else { return }
        interview = saved
        await flow.resume(InterviewProgress(
            answers: saved.answers,
            pendingQuestion: saved.pendingQuestion,
            result: saved.structure.map { WorkspaceProposal(structure: $0, workspaceName: saved.workspaceName) }
        ))
    }

    /// "Create": the interview begins with `firstQuestion`.
    public func start(firstQuestion: InterviewQuestion) {
        guard state == .welcome else { return }
        flow.start(firstQuestion)
    }

    /// "Skip": no interview; the person names the workspace themselves.
    public func skip() {
        flow.cancel()
        update(WorkspaceInterviewState(status: .skipped))
        exit = .skipped
    }

    /// "Start over" from the proposal: the interview begins again.
    public func startOver() {
        isCreating = false
        createFailed = false
        flow.reset()
    }

    /// An option, or the text the person wrote in the free-text option.
    public func answer(_ text: String) async {
        await flow.answer(text)
    }

    public func retry() async {
        await flow.retry()
    }

    /// Takes the folder at `path` (see `WorkspaceStructure.withoutFolder`) out of the proposal.
    public func removeFolder(_ path: [Int]) {
        editProposal { $0.withoutFolder(path) }
    }

    /// Takes the document at `index` of the folder at `folderPath` out of the proposal.
    public func removeDocument(folderPath: [Int], index: Int) {
        editProposal { $0.withoutDocument(folderPath: folderPath, index: index) }
    }

    /// Creates the workspace named `name` (3 to 30 characters, checked by the screen).
    public func create(name: String) async {
        guard case let .concluded(proposal) = flow.step, !isCreating else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        isCreating = true
        createFailed = false

        do {
            _ = try await api.create(name: trimmed, structure: proposal.structure)
            var done = interview
            done.status = .completed
            done.workspaceName = trimmed
            update(done)
            exit = .created
        } catch {
            isCreating = false
            createFailed = true
        }
    }

    private func editProposal(_ edit: (WorkspaceStructure) -> WorkspaceStructure) {
        guard case var .concluded(proposal) = flow.step, !isCreating else { return }
        let structure = edit(proposal.structure)
        guard structure != proposal.structure else { return }
        proposal.structure = structure
        flow.updateResult(proposal)
    }

    /// The interview as the flow has it, saved on the device.
    private func saveProgress(_ progress: InterviewProgress<WorkspaceProposal>) {
        update(WorkspaceInterviewState(
            status: .inProgress,
            answers: progress.answers,
            pendingQuestion: progress.pendingQuestion,
            structure: progress.result?.structure,
            workspaceName: progress.result?.workspaceName
        ))
    }

    /// Keeps `state` as the interview and saves it on the device.
    private func update(_ state: WorkspaceInterviewState) {
        var stamped = state
        stamped.updatedAt = now()
        interview = stamped
        store.save(stamped, userId: userId())
    }
}
