#if os(macOS)
import Foundation
@testable import PresentationAssistantFeature
import Testing
import WrAI
import WrInterview
@testable import WrLocalPresentations

private final class FakeModel: StructuredGenerating {
    var answers: [String]
    init(_ answers: [String]) { self.answers = answers }

    func generate(_ request: StructuredRequest) async throws -> Data {
        guard !answers.isEmpty else { throw URLError(.cannotConnectToHost) }
        return Data(answers.removeFirst().utf8)
    }

    func prewarm() async {}
}

/// Another AI, that is never asked.
private final class OtherMaker: PresentationMaking {
    let ai = PresentationAi.cloud
    let setup: String? = nil
    func prepare() async {}
    func refusal(of answer: String, isFirst: Bool) -> String? { answer.count > 5 ? "Too long" : nil }
    func next(answers: [InterviewAnswer]) async throws -> InterviewTurn<PresentationBrief> { throw InterviewError(message: "Cloud") }
    func make(
        _ brief: PresentationBrief, answers: [InterviewAnswer], folderId: String?, onStage: @escaping (String) -> Void
    ) async throws -> MadePresentation { throw InterviewError(message: "Cloud") }
}

/// The wizard with the AI of this Mac: the same steps as with the cloud.
@Suite final class LocalAssistantTests {
    private let folder = URL.temporaryDirectory.appending(path: "local-assistant-\(UUID().uuidString)")
    private let library: LocalPresentations
    private let defaults = UserDefaults(suiteName: "local-assistant-\(UUID().uuidString)")!

    private let ask = #"{"next":"ask","question":"Who is it for?","options":["Owners","Staff"]}"#
    private let create = #"{"next":"create","question":"","options":[]}"#
    private let summary = #"{"title":"Loyalty","brief":"For owners."}"#
    private let outline = """
    {"language":"en","title":"Other","theme":"mono","cover":{"layout":"cover","title":"Other"},\
    "slides":[{"layout":"timeline","title":"Plan"},{"layout":"bullets","title":"Why"}],"closing":{"layout":"closing","title":"Go"}}
    """

    init() { library = LocalPresentations(folder: folder, aiTasks: AiTasks()) }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opens the presentation the way a browser does.
    private func browse(_ url: URL) {
        Task {
            let (bytes, _) = try await URLSession.shared.bytes(from: url.appending(path: "events"))
            for try await line in bytes.lines where line.hasPrefix("data: ") { break }
        }
    }

    private func assistant(_ model: FakeModel?, others: [any PresentationMaking] = []) -> PresentationAssistantViewModel {
        let maker = LocalPresentationMaker(library: library, model: model) { [self] in browse($0) }
        return PresentationAssistantViewModel(maker: maker, others: others, folderId: "talks", defaults: defaults)
    }

    @Test(.timeLimit(.minutes(1))) func asksShowsTheBriefAndMakesIt() async throws {
        let wizard = assistant(FakeModel([ask, create, summary, #"{"slides":"none"}"#, outline]))
        await wizard.answer("Coffee loyalty program")
        #expect(wizard.state == .asking(InterviewQuestion(text: "Who is it for?", options: ["Owners", "Staff"]), number: 2))
        await wizard.answer("Owners")
        #expect(wizard.state == .ready(PresentationBrief(title: "Loyalty", brief: "For owners.")))

        await wizard.create(PresentationBrief(title: "My title", brief: "For owners, in Lisbon."))
        guard case .done(let made) = wizard.state else { Issue.record("not done: \(wizard.state)"); return }
        #expect(made.isOpen && library.shown == [made.id])
        let saved = try #require(library[made.id])
        #expect(saved.title == "My title" && saved.folderId == "talks")
        #expect(saved.info.request.source == "Coffee loyalty program")
        #expect(saved.info.request.answers.map(\.answer) == ["Owners"])
        #expect(saved.info.request.isBriefChanged == true)
    }

    @Test(.timeLimit(.minutes(1))) func tryingAgainReplacesTheOneThatFailed() async throws {
        let model = FakeModel([create, summary])
        let wizard = assistant(model)
        await wizard.answer("Coffee loyalty program")
        let brief = PresentationBrief(title: "Loyalty", brief: "For owners.")
        await wizard.create(brief)
        guard case .generationFailed(brief, let message) = wizard.state else { Issue.record("\(wizard.state)"); return }
        #expect(message.contains("Ollama"))

        model.answers = [#"{"slides":"none"}"#, outline]
        await wizard.create(brief)
        guard case .done = wizard.state else { Issue.record("\(wizard.state)"); return }
        #expect(library.presentations.count == 1)
    }

    @Test func theAiChangesOnlyBeforeTheFirstAnswerAndIsRemembered() async {
        let wizard = assistant(FakeModel([ask]), others: [OtherMaker()])
        #expect(wizard.ais == [.local, .cloud] && wizard.ai == .local)
        let start = wizard.state
        wizard.ai = .cloud
        #expect(wizard.state == start, "the same first question")
        #expect(wizard.refusal(of: "A long text") == "Too long")
        #expect(assistant(nil, others: [OtherMaker()]).ai == .cloud)

        wizard.ai = .local
        #expect(wizard.refusal(of: String(repeating: "x", count: 10_000)) == nil, "a whole text can be pasted")
        await wizard.answer("Coffee")
        wizard.ai = .cloud
        #expect(wizard.ai == .local)
    }

    @Test func offersWhatIsThere() {
        #expect(PresentationAssistantViewModel(cloud: nil, library: nil, localAi: nil, folderId: nil) == nil)
        let local = PresentationAssistantViewModel(cloud: nil, library: library, localAi: nil, folderId: nil)
        #expect(local?.ais == [.local])
        guard case .setup = local?.state else { Issue.record("says how to set it up"); return }
    }
}
#endif
