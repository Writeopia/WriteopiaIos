import CryptoKit
import Foundation
import Testing
import WrAI
import WrHTTPServer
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
{"language":"pt","title":"Horta","theme":"mono","s1":{"layout":"cover","title":"Uma horta"},\
"s2":{"layout":"timeline","title":"O plano"},"s3":{"layout":"timeline","title":"As pessoas"},\
"s4":{"layout":"closing","title":"Vamos"}}
"""
private let steps = """
{"step":[{"label":"Um","text":"Cavar"},{"label":"Dois","text":"Semear"},{"label":"Três","text":"Regar"}]}
"""
private let request = PresentationRequest(source: "Uma horta na escola", slideCount: 4)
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
        let model = FakeModel([.success(outline)])
        let deck = try await PresentationGenerator(ai: model, catalog: catalog).outline(request, id: "d")

        let schema = model.requests[0].schema.json
        #expect(schema.contains(#""s1":{"type":"object","properties":{"layout":{"type":"string","enum":["cover"]}"#))
        #expect(schema.contains(#""s4":{"type":"object","properties":{"layout":{"type":"string","enum":["closing"]}"#))
        #expect(deck.language == "pt")
        #expect(deck.theme.id == "mono")
        #expect(deck.slides.map(\.layout) == ["cover", "timeline", "bullets", "closing"], "the same layout twice in a row is changed")
        #expect(deck.slides.allSatisfy { $0.status == .pending })
    }

    @Test func aChosenThemeIsKept() async throws {
        let model = FakeModel([.success(outline)])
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
        #expect(!PresentationRequest(source: String(repeating: "字", count: 6000), slideCount: 5).isValid)
        #expect(PresentationRequest(source: String(repeating: "a", count: 6000), slideCount: 5).isValid)
    }
}

@Suite struct LocalPresentationsLibraryTests {
    private let folder = URL.temporaryDirectory.appending(path: "local-presentations-\(UUID().uuidString)")

    private func finish(_ tasks: AiTasks) async { await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix) }

    @Test(.timeLimit(.minutes(1))) func goesOnWhereItStopped() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let tasks = AiTasks()
        let library = LocalPresentations(folder: folder, aiTasks: tasks)
        // The model goes away after the first slide.
        let id = try library.create(request, ai: FakeModel([.success(outline), .success(#"{"subtitle":"Já"}"#)])) { _ in }
        await finish(tasks)
        #expect(tasks.tasks.last?.status == .failed)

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

/// With a real model: LIVE_OLLAMA_MODEL=gemma4:e4b swift test --filter LiveTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_OLLAMA_MODEL"] != nil)) struct LiveTests {
    @Test func makesAPresentation() async throws {
        let environment = ProcessInfo.processInfo.environment
        let ai = OllamaStructured(api: OllamaAPI(baseURL: OllamaAPI.defaultURL), model: environment["LIVE_OLLAMA_MODEL"] ?? "")
        let folder = URL(filePath: environment["LIVE_FOLDER"] ?? NSTemporaryDirectory() + "live-presentations")
        let request = PresentationRequest(
            source: environment["LIVE_SOURCE"] ?? "Why small coffee shops should start a loyalty program. For owners.",
            slideCount: 8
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
}
