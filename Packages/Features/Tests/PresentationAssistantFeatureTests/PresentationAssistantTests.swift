import Foundation
import Testing
import WrInterview
import WrModels
import WrNetwork
import WrPresentations
import WrStorage
@testable import PresentationAssistantFeature

private final class FakeInterview: PresentationInterviewAPI {
    var turns: [Result<InterviewTurn<PresentationBrief>, Error>]
    var asked: [[InterviewAnswer]] = []

    init(_ turns: [Result<InterviewTurn<PresentationBrief>, Error>]) {
        self.turns = turns
    }

    func next(answers: [InterviewAnswer], languages: [String]) async throws -> InterviewTurn<PresentationBrief> {
        asked.append(answers)
        guard !turns.isEmpty else { throw URLError(.notConnectedToInternet) }
        return try turns.removeFirst().get()
    }
}

private final class FakeGenerator: @MainActor BriefPresentationGenerating {
    var results: [Result<WebPresentation, Error>]
    var made: [(title: String, brief: String, folderId: String?)] = []

    init(_ results: [Result<WebPresentation, Error>]) {
        self.results = results
    }

    func generatePresentation(title: String, brief: String, folderId: String?, onStage: @escaping (String) -> Void) async throws -> WebPresentation {
        made.append((title, brief, folderId))
        onStage("planning")
        return try results.removeFirst().get()
    }
}

private let first = InterviewQuestion(text: "How would you like your presentation? Explain it to me.", options: [])
private let who = InterviewQuestion(text: "Who is it for?", options: ["Team", "Board"])
private let brief = PresentationBrief(title: "Q3", brief: "Eight slides for the board.")

private func deck(_ id: String = "p1") throws -> WebPresentation {
    let json = #"{"id":"\#(id)","documentId":"","folderId":"f1","title":"Q3","url":"https://pages.test/\#(id)","sizeBytes":1,"createdAt":0,"updatedAt":0}"#
    return try JSONDecoder().decode(WebPresentation.self, from: Data(json.utf8))
}

@Suite struct PresentationAssistantViewModelTests {
    @Test func theExplanationGoesFirstThenTheAiAsksThenThePresentationIsMade() async throws {
        let interview = FakeInterview([.success(.question(who)), .success(.conclusion(brief))])
        let generator = FakeGenerator([.success(try deck())])
        let viewModel = PresentationAssistantViewModel(api: interview, generator: generator, folderId: "f1", firstQuestion: first)

        #expect(viewModel.state == .asking(first, number: 1), "the first question needs no AI")
        await viewModel.answer("Our Q3 results")
        #expect(viewModel.state == .asking(who, number: 2))
        await viewModel.answer("Board")
        #expect(viewModel.state == .ready(brief))
        #expect(interview.asked.last?.map(\.question) == [first.text, who.text])

        await viewModel.create(PresentationBrief(title: " Q3 results ", brief: " Eight slides, dark. "))

        guard case let .done(presentation) = viewModel.state else {
            Issue.record("not done: \(viewModel.state)")
            return
        }
        #expect(await presentation.link()?.absoluteString == "https://pages.test/p1")
        #expect(generator.made.count == 1)
        #expect(generator.made[0].title == "Q3 results")
        #expect(generator.made[0].brief == "Eight slides, dark.")
        #expect(generator.made[0].folderId == "f1")
    }

    @Test func theBackendsReasonIsShownWhenTheInterviewFails() async {
        let interview = FakeInterview([.failure(InterviewError(message: "The AI is a premium feature."))])
        let viewModel = PresentationAssistantViewModel(api: interview, generator: FakeGenerator([]), folderId: nil, firstQuestion: first)

        await viewModel.answer("A talk")

        #expect(viewModel.state == .failed(message: "The AI is a premium feature."))
    }

    @Test func aFailedGenerationCanBeTriedAgainAndStartOverGoesBackToTheFirstQuestion() async throws {
        let interview = FakeInterview([.success(.conclusion(brief))])
        let generator = FakeGenerator([
            .failure(WebPresentationError("You reached today's limit of presentations. Try again tomorrow.")),
            .success(try deck("p2")),
        ])
        let viewModel = PresentationAssistantViewModel(api: interview, generator: generator, folderId: nil, firstQuestion: first)
        await viewModel.answer("A talk")

        await viewModel.create(brief)
        #expect(viewModel.state == .generationFailed(brief, message: "You reached today's limit of presentations. Try again tomorrow."))
        await viewModel.create(brief)
        guard case .done = viewModel.state else {
            Issue.record("not done: \(viewModel.state)")
            return
        }

        viewModel.startOver()
        #expect(viewModel.state == .asking(first, number: 1))
    }

    @Test func anEmptyTitleOrBriefIsNotCreated() async {
        let interview = FakeInterview([.success(.conclusion(brief))])
        let generator = FakeGenerator([])
        let viewModel = PresentationAssistantViewModel(api: interview, generator: generator, folderId: nil, firstQuestion: first)
        await viewModel.answer("A talk")

        await viewModel.create(PresentationBrief(title: " ", brief: "Slides"))
        await viewModel.create(PresentationBrief(title: "Q3", brief: String(repeating: "x", count: 4001)))

        #expect(viewModel.state == .ready(brief))
        #expect(generator.made.isEmpty)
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

@Suite struct PresentationInterviewServiceTests {
    private func service(_ status: Int, _ body: String) -> (PresentationInterviewService, StubTransport) {
        let transport = StubTransport(status, body)
        let client = APIClient(
            transport: transport,
            tokenStore: InMemoryTokenStore(accessToken: "a", refreshToken: "r"),
            baseURL: URL(string: "https://writeopia.io")!
        )
        return (PresentationInterviewService(client: client), transport)
    }

    @Test func aQuestionComesBack() async throws {
        let (service, transport) = service(200, #"{"question":"Who?","options":["Team","Board"]}"#)

        let turn = try await service.next(answers: [InterviewAnswer(question: "Q", answer: "A")], languages: ["pt-BR"])

        #expect(turn == .question(InterviewQuestion(text: "Who?", options: ["Team", "Board"])))
        #expect(transport.paths == ["/api/ai/presentation-interview/next"])
        #expect(transport.bodies[0].contains(#""answers":[{"#))
        #expect(transport.bodies[0].contains(#""languages":["pt-BR"]"#))
    }

    @Test func theBriefComesBackAsTheConclusion() async throws {
        let (service, _) = service(200, #"{"title":"Q3","brief":"Eight slides.","options":[]}"#)
        let turn = try await service.next(answers: [], languages: [])
        #expect(turn == .conclusion(PresentationBrief(title: "Q3", brief: "Eight slides.")))
    }

    @Test func aFreeAccountIsToldTheAiIsPremium() async {
        let (service, _) = service(403, "")
        await #expect(throws: InterviewError(message: "This feature is only available for premium users using an online workspace")) {
            try await service.next(answers: [], languages: [])
        }
    }

    @Test func anAnswerWithNeitherQuestionNorBriefIsAnError() async {
        let (service, _) = service(200, #"{"error":"Nothing to say"}"#)
        await #expect(throws: InterviewError(message: "Nothing to say")) {
            try await service.next(answers: [], languages: [])
        }
    }
}
