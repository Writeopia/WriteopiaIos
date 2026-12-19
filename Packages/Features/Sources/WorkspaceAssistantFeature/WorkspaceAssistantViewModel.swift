import Foundation
import Observation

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

/// The workspace interview, like `WorkspaceAssistantViewModel` of the Compose app. The first
/// question is the app's own (translated, no wait); every answer is saved, then the cloud AI asks
/// the next question or sums up. Everything is saved on the device after each change, so an
/// interview left half way resumes where it was. The AI ends with the workspace it proposes;
/// `create(name:)` makes it with that structure.
@Observable
public final class WorkspaceAssistantViewModel {
    public static let minNameLength = 3
    public static let maxNameLength = 30

    public private(set) var state: WorkspaceAssistantState = .loading
    public private(set) var exit: WorkspaceAssistantExit?

    private let store: any WorkspaceInterviewStore
    private let api: any WorkspaceInterviewAPI
    private let userId: () -> String
    private let languages: () -> [String]
    private let now: () -> Date

    private var interview = WorkspaceInterviewState()
    /// Bumped whenever the interview is left or begun again, so an answer of the AI that arrives
    /// afterwards is dropped.
    private var generation = 0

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
    }

    public static func isValidName(_ name: String) -> Bool {
        (minNameLength...maxNameLength).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
    }

    /// Reads the saved interview: one left half way resumes, else the welcome.
    public func load() async {
        guard state == .loading else { return }
        if let saved = store.load(userId: userId()), saved.status == .inProgress {
            interview = saved
            await resume()
        } else {
            state = .welcome
        }
    }

    /// "Create": the interview begins with `firstQuestion`.
    public func start(firstQuestion: InterviewQuestion) {
        guard state == .welcome else { return }
        update(WorkspaceInterviewState(pendingQuestion: firstQuestion))
        state = .asking(firstQuestion, number: 1)
    }

    /// "Skip": no interview; the person names the workspace themselves.
    public func skip() {
        generation += 1
        update(WorkspaceInterviewState(status: .skipped))
        exit = .skipped
    }

    /// "Start over" from the proposal: the interview begins again.
    public func startOver() {
        generation += 1
        update(WorkspaceInterviewState())
        state = .welcome
    }

    /// An option, or the text the person wrote in the free-text option.
    public func answer(_ text: String) async {
        guard case .asking = state, let question = interview.pendingQuestion else { return }
        let answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }

        var next = interview
        next.answers.append(InterviewAnswer(question: question.text, answer: answer))
        next.pendingQuestion = nil
        update(next)
        await askNext()
    }

    public func retry() async {
        guard state == .failed else { return }
        await askNext()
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
        guard case .proposal(var proposal) = state, !proposal.isCreating else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        proposal.isCreating = true
        proposal.createFailed = false
        state = .proposal(proposal)

        do {
            _ = try await api.create(name: trimmed, structure: proposal.structure)
            var done = interview
            done.status = .completed
            done.workspaceName = trimmed
            update(done)
            exit = .created
        } catch {
            proposal.isCreating = false
            proposal.createFailed = true
            state = .proposal(proposal)
        }
    }

    private func editProposal(_ edit: (WorkspaceStructure) -> WorkspaceStructure) {
        guard case .proposal(var proposal) = state, !proposal.isCreating else { return }
        let structure = edit(proposal.structure)
        guard structure != proposal.structure else { return }

        var next = interview
        next.structure = structure
        update(next)
        proposal.structure = structure
        state = .proposal(proposal)
    }

    private func resume() async {
        if let pending = interview.pendingQuestion {
            state = .asking(pending, number: interview.answers.count + 1)
        } else if let structure = interview.structure {
            state = proposalState(structure)
        } else if !interview.answers.isEmpty {
            // Closed while the AI thought: it is asked again.
            await askNext()
        } else {
            state = .welcome
        }
    }

    private func askNext() async {
        generation += 1
        let asked = generation
        state = .thinking

        let response: WorkspaceInterviewResponse
        do {
            response = try await api.next(answers: interview.answers, languages: languages())
        } catch {
            if asked == generation { state = .failed }
            return
        }
        guard asked == generation else { return }

        if let structure = response.structure {
            var next = interview
            next.structure = structure
            next.workspaceName = response.workspaceName
            update(next)
            state = proposalState(structure)
        } else if let question = response.question {
            let pending = InterviewQuestion(text: question, options: response.options)
            var next = interview
            next.pendingQuestion = pending
            update(next)
            state = .asking(pending, number: interview.answers.count + 1)
        } else {
            state = .failed
        }
    }

    private func proposalState(_ structure: WorkspaceStructure) -> WorkspaceAssistantState {
        .proposal(.init(structure: structure, suggestedName: interview.workspaceName ?? ""))
    }

    /// Keeps `state` as the interview and saves it on the device.
    private func update(_ state: WorkspaceInterviewState) {
        var stamped = state
        stamped.updatedAt = now()
        interview = stamped
        store.save(stamped, userId: userId())
    }
}
