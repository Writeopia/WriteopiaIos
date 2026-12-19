import Foundation
import Testing
@testable import WorkspaceAssistantFeature
import WrNetwork
import WrStorage

private let user = "user-1"
private let firstQuestion = InterviewQuestion(text: "What are you using Writeopia for?", options: ["Work", "Personal", "Diary"])
private let structure = WorkspaceStructure(folders: [FolderTemplate("Clients"), FolderTemplate("Meetings")])
private let proposal = WorkspaceInterviewResponse(structure: structure, workspaceName: "Acme")

struct Failure: Error {}

/// The AI of the tests: answers `responses` in turn, then fails.
final class FakeInterviewAPI: WorkspaceInterviewAPI {
    var responses: [WorkspaceInterviewResponse] = []
    private(set) var sentAnswers: [[InterviewAnswer]] = []
    private(set) var created: [(name: String, structure: WorkspaceStructure)] = []
    var createFails = false

    func next(answers: [InterviewAnswer], languages: [String]) async throws -> WorkspaceInterviewResponse {
        sentAnswers.append(answers)
        guard !responses.isEmpty else { throw Failure() }
        return responses.removeFirst()
    }

    func create(name: String, structure: WorkspaceStructure) async throws -> String {
        if createFails { throw Failure() }
        created.append((name, structure))
        return "ws-1"
    }
}

private func question(_ text: String) -> WorkspaceInterviewResponse {
    WorkspaceInterviewResponse(question: text, options: ["A", "B"])
}

@Suite struct WorkspaceAssistantViewModelTests {
    let store = InMemoryWorkspaceInterviewStore()
    let api = FakeInterviewAPI()

    private func viewModel() -> WorkspaceAssistantViewModel {
        WorkspaceAssistantViewModel(store: store, api: api, userId: { user }, languages: { ["en"] }, now: { Date(timeIntervalSince1970: 1) })
    }

    private func started() async -> WorkspaceAssistantViewModel {
        let viewModel = viewModel()
        await viewModel.load()
        viewModel.start(firstQuestion: firstQuestion)
        return viewModel
    }

    private func proposalOf(_ viewModel: WorkspaceAssistantViewModel) -> WorkspaceAssistantState.Proposal? {
        if case let .proposal(proposal) = viewModel.state { return proposal }
        return nil
    }

    @Test func theInterviewAsksUntilTheAIProposesThenCreatesWithItsStructure() async {
        api.responses = [question("Who uses it?"), proposal]
        let viewModel = await started()
        #expect(viewModel.state == .asking(firstQuestion, number: 1))

        await viewModel.answer("Work")
        #expect(viewModel.state == .asking(InterviewQuestion(text: "Who uses it?", options: ["A", "B"]), number: 2))

        await viewModel.answer("  My whole team  ")
        #expect(proposalOf(viewModel)?.suggestedName == "Acme")
        #expect(proposalOf(viewModel)?.structure == structure)
        #expect(api.sentAnswers.last == [
            InterviewAnswer(question: firstQuestion.text, answer: "Work"),
            InterviewAnswer(question: "Who uses it?", answer: "My whole team"),
        ])

        await viewModel.create(name: " Acme Inc ")
        #expect(api.created.map(\.name) == ["Acme Inc"])
        #expect(api.created.first?.structure == structure)
        #expect(viewModel.exit == .created)
        #expect(store.load(userId: user)?.status == .completed)
    }

    @Test func aRemovedFolderLeavesTheProposalIsSavedAndIsNotCreated() async {
        api.responses = [proposal]
        let viewModel = await started()
        await viewModel.answer("Work")

        viewModel.removeFolder([0])
        #expect(proposalOf(viewModel)?.structure.folders.map(\.name) == ["Meetings"])
        #expect(store.load(userId: user)?.structure == proposalOf(viewModel)?.structure)

        await viewModel.create(name: "Acme")
        #expect(api.created.first?.structure.folders.map(\.name) == ["Meetings"])
    }

    @Test func aRemovedDocumentLeavesTheProposalAndIsSaved() async {
        api.responses = [
            WorkspaceInterviewResponse(
                structure: WorkspaceStructure(folders: [FolderTemplate("Clients", documents: [DocumentTemplate("Brief")])]),
                workspaceName: "Acme"
            ),
        ]
        let viewModel = await started()
        await viewModel.answer("Work")

        viewModel.removeDocument(folderPath: [0], index: 0)
        let expected = WorkspaceStructure(folders: [FolderTemplate("Clients")])
        #expect(proposalOf(viewModel)?.structure == expected)
        #expect(store.load(userId: user)?.structure == expected)
    }

    @Test func anInterviewLeftHalfWayResumesAtItsQuestion() async {
        api.responses = [question("Who uses it?")]
        await started().answer("Diary")

        let again = viewModel()
        await again.load()
        #expect(again.state == .asking(InterviewQuestion(text: "Who uses it?", options: ["A", "B"]), number: 2))
        #expect(store.load(userId: user)?.answers == [InterviewAnswer(question: firstQuestion.text, answer: "Diary")])
    }

    @Test func anInterviewClosedWhileTheAIThoughtAsksItAgain() async {
        store.save(WorkspaceInterviewState(answers: [InterviewAnswer(question: "Q", answer: "A")]), userId: user)
        api.responses = [proposal]

        let viewModel = viewModel()
        await viewModel.load()
        #expect(proposalOf(viewModel) != nil)
        #expect(api.sentAnswers == [[InterviewAnswer(question: "Q", answer: "A")]])

        // And the proposal itself comes back from the device, without asking again.
        let again = self.viewModel()
        await again.load()
        #expect(proposalOf(again)?.structure == structure)
        #expect(api.sentAnswers.count == 1)
    }

    @Test func aFailureCanBeTriedAgain() async {
        let viewModel = await started()
        await viewModel.answer("Work")
        #expect(viewModel.state == .failed)

        api.responses = [proposal]
        await viewModel.retry()
        #expect(proposalOf(viewModel) != nil)
        #expect(api.sentAnswers.count == 2)
    }

    @Test func skippingIsSavedAndTheNextTimeStartsFromTheWelcome() async {
        let viewModel = await started()
        viewModel.skip()
        #expect(viewModel.exit == .skipped)
        #expect(store.load(userId: user)?.status == .skipped)

        let again = self.viewModel()
        await again.load()
        #expect(again.state == .welcome)
    }

    @Test func aWorkspaceThatCantBeCreatedLeavesTheProposalWithTheError() async {
        api.responses = [proposal]
        api.createFails = true
        let viewModel = await started()
        await viewModel.answer("Work")

        await viewModel.create(name: "Acme")
        #expect(proposalOf(viewModel)?.createFailed == true)
        #expect(proposalOf(viewModel)?.isCreating == false)
        #expect(viewModel.exit == nil)
    }

    @Test func startingOverClearsTheInterview() async {
        api.responses = [proposal]
        let viewModel = await started()
        await viewModel.answer("Work")

        viewModel.startOver()
        #expect(viewModel.state == .welcome)
        #expect(store.load(userId: user)?.answers == [])
    }

    @Test func namesOf3To30Characters() {
        #expect(!WorkspaceAssistantViewModel.isValidName(" ab "))
        #expect(WorkspaceAssistantViewModel.isValidName("abc"))
        #expect(!WorkspaceAssistantViewModel.isValidName(String(repeating: "a", count: 31)))
    }
}

@Suite struct StructureEditsTests {
    let structure = WorkspaceStructure(
        folders: [
            FolderTemplate("Projects", folders: [FolderTemplate("Active"), FolderTemplate("Archive")], documents: [DocumentTemplate("Brief")]),
            FolderTemplate("Meetings"),
        ],
        documents: [DocumentTemplate("Inbox")]
    )

    @Test func aTopLevelFolderGoesWithEverythingInside() {
        #expect(structure.withoutFolder([0]) == WorkspaceStructure(folders: [FolderTemplate("Meetings")], documents: [DocumentTemplate("Inbox")]))
    }

    @Test func aSubfolderGoesAndItsParentStays() {
        let result = structure.withoutFolder([0, 1])
        #expect(result.folders[0].folders.map(\.name) == ["Active"])
        #expect(result.folders[0].documents.map(\.title) == ["Brief"])
        #expect(result.folders.map(\.name) == ["Projects", "Meetings"])
    }

    @Test func aPathThatLeadsNowhereChangesNothing() {
        #expect(structure.withoutFolder([5]) == structure)
        #expect(structure.withoutFolder([1, 0]) == structure)
        #expect(structure.withoutFolder([]) == structure)
    }

    @Test func aDocumentInAFolderGoesAndTheFolderStays() {
        let result = structure.withoutDocument(folderPath: [0], index: 0)
        #expect(result.folders[0].documents.isEmpty)
        #expect(result.folders[0].folders.map(\.name) == ["Active", "Archive"])
        #expect(result.documents.map(\.title) == ["Inbox"])
    }

    @Test func aDocumentOutsideAnyFolderGoes() {
        var expected = structure
        expected.documents = []
        #expect(structure.withoutDocument(folderPath: [], index: 0) == expected)
    }

    @Test func aDocumentThatIsNotThereChangesNothing() {
        #expect(structure.withoutDocument(folderPath: [], index: 3) == structure)
        #expect(structure.withoutDocument(folderPath: [1], index: 0) == structure)
        #expect(structure.withoutDocument(folderPath: [0, 4], index: 0) == structure)
    }

    @Test func thePreviewListsTheTreeInTheOrderOfASideMenu() {
        let rows = PreviewItem.rows(of: structure)
        #expect(rows.map(\.title) == ["Projects", "Active", "Archive", "Brief", "Meetings", "Inbox"])
        #expect(rows.map(\.depth) == [0, 1, 1, 1, 0, 0])
        #expect(rows[3].path == [0] && rows[3].document == 0)
        #expect(Set(rows.map(\.id)).count == rows.count)
    }
}

private final class StubTransport: HTTPTransport {
    private(set) var bodies: [String] = []
    private(set) var paths: [String] = []
    let status: Int
    let body: String

    init(_ status: Int, _ body: String) {
        self.status = status
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        paths.append(request.url!.path())
        bodies.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct WorkspaceInterviewServiceTests {
    private func service(_ status: Int, _ body: String) -> (WorkspaceInterviewService, StubTransport) {
        let transport = StubTransport(status, body)
        let client = APIClient(
            transport: transport,
            tokenStore: InMemoryTokenStore(accessToken: "a", refreshToken: "r"),
            baseURL: URL(string: "https://writeopia.io")!
        )
        return (WorkspaceInterviewService(client: client), transport)
    }

    @Test func aQuestionComesBack() async throws {
        let (service, transport) = service(200, #"{"question":"Who?","options":["Me","Team"]}"#)
        let response = try await service.next(answers: [InterviewAnswer(question: "Q", answer: "A")], languages: ["pt-BR"])

        #expect(response.question == "Who?")
        #expect(response.options == ["Me", "Team"])
        #expect(transport.paths == ["/api/ai/workspace-interview/next"])
        #expect(transport.bodies[0].contains(#""languages":["pt-BR"]"#))
    }

    @Test func aProposalWithoutListsReadsThemAsEmpty() async throws {
        let (service, _) = service(200, #"{"structure":{"folders":[{"name":"Clients"}]},"workspaceName":"Acme"}"#)
        let response = try await service.next(answers: [], languages: [])
        #expect(response.structure == WorkspaceStructure(folders: [FolderTemplate("Clients")]))
        #expect(response.options.isEmpty)
    }

    @Test func anAnswerWithNeitherQuestionNorStructureIsAnError() async {
        let (service, _) = service(200, #"{"error":"Nothing to say"}"#)
        await #expect(throws: WorkspaceInterviewError(message: "Nothing to say")) {
            try await service.next(answers: [], languages: [])
        }
    }

    @Test func anErrorStatusIsAnError() async {
        let (service, _) = service(429, #"{"error":"Monthly quota exceeded"}"#)
        await #expect(throws: (any Error).self) {
            try await service.next(answers: [], languages: [])
        }
    }

    @Test func theWorkspaceIsCreatedWithItsStructure() async throws {
        let (service, transport) = service(201, #"{"workspaceId":"ws-1"}"#)
        let id = try await service.create(name: "Acme", structure: WorkspaceStructure(folders: [FolderTemplate("Clients")]))

        #expect(id == "ws-1")
        #expect(transport.paths == ["/api/ai/workspace-interview/workspace"])
        #expect(transport.bodies[0].contains(#""name":"Acme""#))
        #expect(transport.bodies[0].contains(#""Clients""#))
    }

    @Test func aRefusedWorkspaceIsAnErrorWithTheMessage() async {
        let (service, _) = service(400, #"{"error":"The name must have 3 to 30 characters"}"#)
        await #expect(throws: APIError.badRequest("The name must have 3 to 30 characters")) {
            try await service.create(name: "ab", structure: WorkspaceStructure())
        }
    }
}

@Suite struct PreferencesWorkspaceInterviewStoreTests {
    @Test func eachUserKeepsTheirOwnInterview() {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let store = PreferencesWorkspaceInterviewStore(preferences: Preferences(defaults: defaults))
        let ana = WorkspaceInterviewState(answers: [InterviewAnswer(question: "Q", answer: "A")], structure: structure)

        store.save(ana, userId: "ana")
        store.save(WorkspaceInterviewState(status: .skipped), userId: "bo")

        let again = PreferencesWorkspaceInterviewStore(preferences: Preferences(defaults: defaults))
        #expect(again.load(userId: "ana") == ana)
        #expect(again.load(userId: "bo")?.status == .skipped)
        #expect(again.load(userId: "cy") == nil)
    }
}
