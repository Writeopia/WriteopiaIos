import CryptoKit
import Foundation
import Testing
import WrAI
import WrHTTPServer
import WrInterview
import WrLocalAI
@testable import WrLocalPresentations

/// Answers in order; keeps what it was asked.
private final class FakeModel: StructuredGenerating {
    var answers: [Result<String, Error>]
    private(set) var requests: [StructuredRequest] = []

    init(_ answers: [Result<String, Error>]) { self.answers = answers }

    func generate(_ request: StructuredRequest) async throws -> Data {
        requests.append(request)
        guard !answers.isEmpty else { throw URLError(.cannotConnectToHost) }
        return Data(try answers.removeFirst().get().utf8)
    }

    func prewarm() async {}
}

private let outline = """
{"language":"pt","title":"Horta","theme":"mono","cover":{"layout":"cover","title":"Uma horta"},\
"slides":[{"layout":"timeline","title":"O plano"},{"layout":"timeline","title":"As pessoas"}],\
"closing":{"layout":"closing","title":"Vamos"}}
"""
private let noCount = #"{"slides":"none"}"#
private let steps = """
{"step":[{"label":"Um","text":"Cavar"},{"label":"Dois","text":"Semear"},{"label":"Três","text":"Regar"}]}
"""
private let request = PresentationRequest(source: "Uma horta na escola")
private let catalog = try! SlidesFramework.bundled.catalog()

private func texts(_ slide: Slide) -> [String: String] {
    Dictionary(uniqueKeysWithValues: slide.fields.map { ($0.key, $0.text) })
}

@Suite struct BundledFrameworkTests {
    @Test func theCopyIsTheOneThatWasBuilt() throws {
        let lines = String(decoding: try SlidesFramework.bundled.data("checksums.txt"), as: UTF8.self).split(separator: "\n")
        #expect(lines.count == 6)
        for line in lines {
            let parts = line.split(separator: " ")
            let sum = SHA256.hash(data: try SlidesFramework.bundled.data(String(parts[1])))
            #expect(sum.map { String(format: "%02x", $0) }.joined() == parts[0], "\(parts[1]) was changed by hand")
        }
    }

    @Test func anExportCannotCloseItsScript() throws {
        let deck = Deck(id: "d", title: "</script><b>", language: "en", theme: .init(id: "mono"), slides: [])
        let page = String(decoding: try SlidesFramework.bundled.export(deck), as: UTF8.self)
        #expect(page.contains(#"id="writeopia-content">{"#))
        #expect(!page.contains("</script><b>"))
    }
}

@Suite struct GeneratorTests {
    @Test func theSchemaFixesTheFirstAndLastSlides() async throws {
        let model = FakeModel([.success(noCount), .success(outline)])
        let deck = try await PresentationGenerator(ai: model, catalog: catalog).outline(request, id: "d")

        let schema = model.requests[1].schema.json
        #expect(schema.contains(#""cover":{"type":"object","properties":{"layout":{"type":"string","enum":["cover"]}"#))
        #expect(schema.contains(#""closing":{"type":"object","properties":{"layout":{"type":"string","enum":["closing"]}"#))
        #expect(deck.language == "pt")
        #expect(deck.theme.id == "mono")
        #expect(deck.slides.map(\.layout) == ["cover", "timeline", "bullets", "closing"], "the same layout twice in a row is changed")
        #expect(deck.slides.allSatisfy { $0.status == .pending })
    }

    @Test func aNumberOfSlidesAskedForIsInTheSchema() async throws {
        let model = FakeModel([.success(#"{"slides":"4"}"#), .success(outline)])
        let deck = try await PresentationGenerator(ai: model, catalog: catalog).outline(request, id: "d")
        #expect(deck.slides.count == 4)
        #expect(model.requests[1].schema.json.contains(#""slides":{"type":"array","minItems":2,"maxItems":2"#))
    }

    @Test func aChosenThemeIsKept() async throws {
        let model = FakeModel([.success(noCount), .success(outline)])
        var request = request
        request.theme = "aurora"
        let deck = try await PresentationGenerator(ai: model, catalog: catalog).outline(request, id: "d")
        #expect(deck.theme.id == "aurora")
    }

    private func write(_ answers: [Result<String, Error>]) async throws -> (Slide, FakeModel) {
        let slide = Slide(id: "s2", layout: "timeline", status: .pending, fields: [.init("title", "O plano")])
        let deck = Deck(id: "d", title: "Horta", language: "pt", theme: .init(id: "mono"), slides: [slide])
        let model = FakeModel(answers)
        return (try await PresentationGenerator(ai: model, catalog: catalog).write(slide, of: deck, request: request), model)
    }

    @Test func textsGetTheKeysOfTheFramework() async throws {
        let (slide, _) = try await write([.success(steps)])
        #expect(slide.status == .ready)
        #expect(slide.fields.map(\.key) == ["title", "step1Label", "step1Text", "step2Label", "step2Text", "step3Label", "step3Text"])
        #expect(texts(slide)["step2Text"] == "Semear")
    }

    @Test func aBadAnswerIsAskedAgainWithTheReason() async throws {
        let (slide, model) = try await write([.success(#"{"step":[]}"#), .success(steps)])
        #expect(slide.status == .ready)
        #expect(model.requests[1].prompt.contains("at least 3 items"))
        #expect(model.requests[1].prompt.hasPrefix(model.requests[0].prompt), "the start stays, so it isn't read again")
    }

    @Test func twoBadAnswersFailOnlyTheSlide() async throws {
        let (slide, _) = try await write([.success("{"), .failure(StructuredAnswerError("too long"))])
        #expect(slide.status == .failed)
        #expect(slide.title == "O plano")
    }

    @Test func aTextStillTooLongEndsAtAWord() async throws {
        let long = steps.replacingOccurrences(of: "Semear", with: String(repeating: "palavra ", count: 30))
        let (slide, model) = try await write([.success(long), .success(long)])
        let text = try #require(texts(slide)["step2Text"])
        #expect(model.requests.count == 2)
        #expect(text.count <= 80)
        #expect(text.hasSuffix("palavra…"))
    }

    @Test func anUnreachableModelIsNotAFailedSlide() async {
        await #expect(throws: URLError.self) { try await write([]) }
    }

    @Test func textsWithoutSpacesAreCutToo() {
        #expect(String(repeating: "字", count: 50).shortened(to: 10).count == 10)
    }

    @Test func theSourceSizeIsLimited() {
        #expect(!PresentationRequest(source: String(repeating: "字", count: 6000)).isValid)
        #expect(PresentationRequest(source: String(repeating: "a", count: 6000)).isValid)
    }
}

@Suite struct InterviewTests {
    private func turn(next: String, question: String = "Para quem é?", options: String = #""Pais","Alunos""#) -> Result<String, Error> {
        .success(#"{"audienceKnown":"no","next":"\#(next)","question":"\#(question)","options":[\#(options)]}"#)
    }

    private func start(_ model: FakeModel) async -> InterviewFlow<PresentationRequest> {
        let flow = LocalPresentationInterview(ai: model).flow(for: request)
        await flow.resume(InterviewProgress(answers: [InterviewAnswer(question: "?", answer: request.source)]))
        return flow
    }

    @Test func asksThenGivesTheRequestWithTheAnswers() async {
        let model = FakeModel([turn(next: "ask"), turn(next: "create", question: "")])
        let flow = await start(model)
        #expect(flow.step == .asking(InterviewQuestion(text: "Para quem é?", options: ["Pais", "Alunos"]), number: 2))
        await flow.answer("Pais")
        var expected = request
        expected.answers = [InterviewAnswer(question: "Para quem é?", answer: "Pais")]
        #expect(flow.step == .concluded(expected))
        #expect(model.requests[1].prompt.contains("Para quem é?\n→ Pais"))
        #expect(expected.context.contains("→ Pais"), "the slides are written with the answers")
    }

    @Test func stopsAfterTheLastQuestionWithoutAskingTheModel() async {
        let model = FakeModel((1...5).map { turn(next: "ask", question: "Pergunta \($0)?") })
        let flow = await start(model)
        for _ in 1...3 { await flow.answer("sim") }
        guard case .concluded = flow.step else { return #expect(Bool(false), "\(flow.step)") }
        #expect(model.requests.count == 3)
    }

    @Test func theSameQuestionIsNotAskedTwice() async {
        let flow = await start(FakeModel([turn(next: "ask"), turn(next: "ask")]))
        await flow.answer("Pais")
        guard case .concluded = flow.step else { return #expect(Bool(false), "\(flow.step)") }
    }

    @Test func unreadableAnswersDontStopThePerson() async {
        let flow = await start(FakeModel([.success("{"), .success("{")]))
        #expect(flow.step == .concluded(request))
    }

    @Test func saysWhenTheModelIsAway() async {
        let flow = await start(FakeModel([]))
        guard case .failed(let message) = flow.step else { return #expect(Bool(false), "\(flow.step)") }
        #expect(message?.contains("Ollama") == true)
    }

    @Test func theLanguageComesFromTheTextOrFromTheMac() {
        let language = { PresentationRequest.language(of: $0, preferred: ["pt-BR", "en-US"]) }
        #expect(language("Why small coffee shops should start a loyalty program") == "en")
        #expect(language("Uma apresentação sobre a horta da escola, para os pais") == "pt")
        #expect(language("コーヒーショップの会員プログラムについて") == "ja")
        #expect(language("OKR 2027") == "pt")
        #expect(PresentationRequest(source: "Why small coffee shops should start a loyalty program").context.contains("Write in English"))
    }

    @Test func readsTheRequestsSavedBefore() throws {
        let saved = Data(#"{"source":"Horta","slideCount":8}"#.utf8)
        #expect(try JSONDecoder().decode(PresentationRequest.self, from: saved) == PresentationRequest(source: "Horta"))
    }
}

@Suite struct LocalPresentationsLibraryTests {
    private let folder = URL.temporaryDirectory.appending(path: "local-presentations-\(UUID().uuidString)")

    private func finish(_ tasks: AiTasks) async { await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix) }

    @Test(.timeLimit(.minutes(1))) func knowsWhenABrowserShowsIt() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let tasks = AiTasks()
        let library = LocalPresentations(folder: folder, aiTasks: tasks)
        let model = FakeModel([
            .success(noCount), .success(outline), .success(#"{"subtitle":"Já"}"#), .success(steps),
            .success(#"{"point":["a","b","c"]}"#), .success(#"{"text":"Já"}"#),
        ])
        var address: URL?
        let id = try library.create(request, ai: model) { address = $0 }
        await finish(tasks)
        #expect(library.failures[id] == nil)
        let url = try #require(address)
        #expect(library.shown.isEmpty, "opening the address is not enough")
        let (bytes, _) = try await URLSession.shared.bytes(from: url.appending(path: "events"))
        for try await line in bytes.lines where line.hasPrefix("data: ") { break }
        #expect(library.shown == [id])
    }

    @Test(.timeLimit(.minutes(1))) func goesOnWhereItStopped() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let tasks = AiTasks()
        let library = LocalPresentations(folder: folder, aiTasks: tasks)
        // The model goes away after the first slide.
        let id = try library.create(request, ai: FakeModel([.success(noCount), .success(outline), .success(#"{"subtitle":"Já"}"#)])) { _ in }
        await finish(tasks)
        #expect(tasks.tasks.last?.status == .failed)
        #expect(library.failures[id]?.contains("Ollama") == true)

        // As after opening the app again.
        let later = LocalPresentations(folder: folder, aiTasks: tasks)
        #expect(later[id]?.deck?.slides.map(\.status) == [.ready, .pending, .pending, .pending])
        let model = FakeModel([.success(steps), .success(#"{"point":["a","b","c"]}"#), .success(#"{"text":"Já"}"#)])
        later.resume(id, ai: model) { _ in }
        await finish(tasks)
        #expect(later[id]?.isFinished == true)
        #expect(model.requests.count == 3)

        try later.delete(id)
        #expect(LocalPresentations(folder: folder, aiTasks: tasks).presentations.isEmpty)
    }
}

#if os(macOS)
@Suite struct SlidesServerTests {
    private let deck = Deck(
        id: "d1", title: "Horta", language: "pt", theme: .init(id: "mono"),
        slides: [Slide(id: "s1", layout: "cover", status: .ready, fields: [.init("title", "Linha\nnova")])]
    )

    private func get(_ url: URL, host: String? = nil) async throws -> (Int, String) {
        var request = URLRequest(url: url)
        if let host { request.setValue(host, forHTTPHeaderField: "Host") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }

    @Test func servesTheDeckAndNothingElse() async throws {
        let server = SlidesServer(framework: .bundled) { [deck] in $0 == "d1" ? deck : nil }
        defer { server.stop() }
        let url = try await server.url(for: "d1")
        #expect(try await get(url).1.contains("slides.js"))
        #expect(try await get(url.appending(path: "slides.js")).0 == 200)
        let json = try await get(url.appending(path: "deck.json")).1
        #expect(try JSONDecoder().decode(Deck.self, from: Data(json.utf8)) == deck)

        let port = try #require(server.port)
        func status(_ path: String, host: String? = nil, method: String = "GET") -> SlidesServer.Answer {
            server.respond(to: HTTPRequest(method: method, path: path, headers: ["host": host ?? "127.0.0.1:\(port)"]))
        }
        let missing = SlidesServer.Answer.data(httpResponse(status: 404))
        for path in ["/", "/wrong/d1/", "/\(server.token)/d2/", "/\(server.token)/d1/catalog.json",
                     "/\(server.token)/d1/../../x", "/\(server.token)/d1/..%2f..%2fx", "/\(server.token)/../"] {
            #expect(status(path) == missing, "\(path)")
        }
        #expect(status("/\(server.token)/d1/", host: "evil.example:\(port)") == .data(httpResponse(status: 403)))
        #expect(status("/\(server.token)/d1/", method: "POST") == .data(httpResponse(status: 405)))
    }

    @Test func usesAnotherPortWhenItsOwnIsTaken() async throws {
        let first = SlidesServer(framework: .bundled) { _ in nil }
        let second = SlidesServer(framework: .bundled) { _ in nil }
        defer { first.stop(); second.stop() }
        _ = try await first.url(for: "a")
        _ = try await second.url(for: "a")
        #expect(first.port != second.port)
    }

    @Test(.timeLimit(.minutes(1))) func sendsTheDeckAgainWhenItChanges() async throws {
        let server = SlidesServer(framework: .bundled) { [deck] _ in deck }
        defer { server.stop() }
        let (bytes, _) = try await URLSession.shared.bytes(from: try await server.url(for: "d1").appending(path: "events"))
        var changed = deck
        changed.title = "Depois"
        var titles: [String] = []
        for try await line in bytes.lines where line.hasPrefix("data: ") {
            titles.append(try JSONDecoder().decode(Deck.self, from: Data(line.dropFirst(6).utf8)).title)
            if titles.count == 2 { break }
            server.changed(changed)
        }
        #expect(titles == ["Horta", "Depois"])
    }
}
#endif

/// Prints how long each call takes and what it answered.
private final class TimedModel: StructuredGenerating {
    let ai: OllamaStructured

    init(_ ai: OllamaStructured) { self.ai = ai }

    func generate(_ request: StructuredRequest) async throws -> Data {
        let start = ContinuousClock.now
        let answer = try await ai.generate(request)
        let refused = request.prompt.components(separatedBy: "was refused: ").dropFirst().last.map { " AGAIN: \($0)" } ?? ""
        print("LIVE   call \(ContinuousClock.now - start), \(answer.count) bytes\(refused)")
        return answer
    }

    func prewarm() async { await ai.prewarm() }
}

/// With a real model: LIVE_OLLAMA_MODEL=gemma4:e4b swift test --filter LiveTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_OLLAMA_MODEL"] != nil)) struct LiveTests {
    @Test func makesAPresentation() async throws {
        let environment = ProcessInfo.processInfo.environment
        let ai = OllamaStructured(api: OllamaAPI(baseURL: OllamaAPI.defaultURL), model: environment["LIVE_OLLAMA_MODEL"] ?? "")
        let folder = URL(filePath: environment["LIVE_FOLDER"] ?? NSTemporaryDirectory() + "live-presentations")
        let request = PresentationRequest(
            source: environment["LIVE_SOURCE"] ?? "Why small coffee shops should start a loyalty program. For owners."
        )
        let tasks = AiTasks()
        let library = LocalPresentations(folder: folder, aiTasks: tasks)
        await ai.prewarm()
        let start = ContinuousClock.now
        var opened: Duration?
        let id = try library.create(request, ai: ai) { _ in opened = ContinuousClock.now - start }
        var firstSlide: Duration?
        while library.isWorking(on: id) {
            if firstSlide == nil, library[id]?.deck?.slides.first?.status == .ready { firstSlide = ContinuousClock.now - start }
            try await Task.sleep(for: .milliseconds(100))
        }
        print("LIVE outline \(String(describing: opened)) first slide \(String(describing: firstSlide)) all \(ContinuousClock.now - start) error \(tasks.tasks.last?.errorMessage ?? "none")")
        print("LIVE deck \(folder.path)/\(id)/deck.json")
        #expect(library[id]?.isFinished == true)
        try library.export(id).write(to: folder.appending(path: "\(id).html"))
    }

    @Test func asksAndDecidesTheLength() async throws {
        let ai = TimedModel(OllamaStructured(api: OllamaAPI(baseURL: OllamaAPI.defaultURL), model: ProcessInfo.processInfo.environment["LIVE_OLLAMA_MODEL"] ?? ""))
        let sources = [
            "Coffee loyalty program",
            "Apresentação de 5 slides sobre a horta da escola, para os pais, para conseguir voluntários: precisamos de 20 metros quadrados, 3 voluntários e começar em março.",
            "Ten slides about sleep for tired students, so they go to bed earlier. Cover phones, caffeine and naps.",
            "Board review to get approval to hire 5 engineers. Revenue grew 12 percent, churn fell from 4 to 3 percent, the app is 7 weeks late.",
        ]
        for source in sources {
            var request = PresentationRequest(source: source)
            let start = ContinuousClock.now
            let turn = try await LocalPresentationInterview(ai: ai).next(request)
            print("LIVE \(ContinuousClock.now - start) \(source.prefix(30)) -> \(turn)".prefix(420))
            if case .question(let question) = turn {
                request.answers = [InterviewAnswer(question: question.text, answer: question.options.first ?? "New customers")]
            }
            let deck = try await PresentationGenerator(ai: ai, catalog: catalog).outline(request, id: "d")
            print("LIVE   \(deck.slides.count) slides: \(deck.slides.map(\.title))")
        }
    }
}
