import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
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
private let noCount = #"{"words":"none","asked":"no","slides":0}"#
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
        let page = String(decoding: try SlidesFramework.bundled.export(deck) { _ in Data() }, as: UTF8.self)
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
        let model = FakeModel([.success(#"{"words":"four slides","asked":"yes","slides":4}"#), .success(outline)])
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

    @Test func figuresAndQuotesNeedASourceThatHasThem() {
        func offered(_ texts: String..., slidesAsked: Int? = nil) -> Set<String> {
            Set(catalog.layouts(at: .middle, for: SourceText(texts, slidesAsked: slidesAsked)).map(\.id)).intersection(["number", "quote"])
        }
        #expect(offered("A garden for the school").isEmpty)
        #expect(offered("5 slides about the garden", slidesAsked: 5).isEmpty)
        #expect(offered("5 slides about 5 gardens", slidesAsked: 5) == ["number"])
        #expect(offered("The \"Green Team\" helps").isEmpty, "a name")
        #expect(offered("Ana said: “we eat what we plant”") == ["quote"])
        #expect(offered("A garden", "It grew 12%") == ["number"], "an answer counts too")
    }

    @Test func whatIsNotInTheSourceIsNoticed() {
        let source = SourceText(["Revenue grew 12 percent to $1,200. Ana said: “we eat what we plant”."])
        #expect(source.has("12%", .number) && source.has("$1,200", .number))
        #expect(!source.has("13%", .number) && !source.has("2%", .number) && !source.has("many", .number))
        #expect(source.has("“We eat what we plant.”", .words) && source.has("Ana", .words))
        #expect(!source.has("we eat what we grow", .words) && !source.has("An", .words) && !source.has("”", .words))
    }

    private func write(layout: String, _ answers: [String]) async throws -> (Slide, FakeModel) {
        let slide = Slide(id: "s2", layout: layout, status: .pending, fields: [.init("title", "Growth")])
        let deck = Deck(id: "d", title: "Review", language: "en", theme: .init(id: "mono"), slides: [slide])
        let model = FakeModel(answers.map { .success($0) })
        let request = PresentationRequest(source: "Revenue grew 12 percent. Ana said: “we eat what we plant”.")
        return (try await PresentationGenerator(ai: model, catalog: catalog).write(slide, of: deck, request: request), model)
    }

    @Test func aMadeUpFigureBecomesAnotherLayout() async throws {
        let invented = #"{"number":"40%","text":"more revenue"}"#
        let (slide, model) = try await write(layout: "number", [invented, invented, #"{"point":["a","b","c"]}"#])
        #expect(model.requests[1].prompt.contains("not in the source"))
        #expect(slide.layout == "bullets" && slide.status == .ready)
        #expect(slide.fields.map(\.key) == ["title", "point1", "point2", "point3"])

        let (kept, _) = try await write(layout: "number", [#"{"number":"12%","text":"more revenue"}"#])
        #expect(kept.layout == "number" && texts(kept)["number"] == "12%")
    }

    @Test func anUnknownAuthorIsLeftOut() async throws {
        let (slide, _) = try await write(layout: "quote", [#"{"quote":"We eat what we plant","author":"none"}"#])
        #expect(slide.status == .ready && slide.fields.map(\.key) == ["title", "quote"])
        let (signed, _) = try await write(layout: "quote", [#"{"quote":"We eat what we plant","author":"Ana"}"#])
        #expect(texts(signed)["author"] == "Ana")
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

    private let understood = Result<String, Error>.success(#"{"title":"A horta","brief":"Para os pais."}"#)

    /// What the model concludes with.
    private func approved(_ answers: [InterviewAnswer] = [], title: String = "A horta", brief: String = "Para os pais.") -> PresentationRequest {
        var expected = request
        expected.answers = answers
        expected.title = title
        expected.brief = brief
        return expected
    }

    private func start(_ model: FakeModel) async -> InterviewFlow<PresentationRequest> {
        let flow = InterviewFlow { try await LocalPresentationInterview(ai: model).next(PresentationRequest(answers: $0)) }
        await flow.resume(InterviewProgress(answers: [InterviewAnswer(question: "?", answer: request.source)]))
        return flow
    }

    @Test func asksThenGivesTheRequestWithTheAnswers() async {
        let model = FakeModel([turn(next: "ask"), turn(next: "create", question: ""), understood])
        let flow = await start(model)
        #expect(flow.step == .asking(InterviewQuestion(text: "Para quem é?", options: ["Pais", "Alunos"]), number: 2))
        await flow.answer("Pais")
        let expected = approved([InterviewAnswer(question: "Para quem é?", answer: "Pais")])
        #expect(flow.step == .concluded(expected))
        #expect(model.requests[1].prompt.contains("Para quem é?\n→ Pais"))
        #expect(expected.context.contains("→ Pais"), "the slides are written with the answers")
    }

    @Test func theModelDecidesHowManyQuestionsUpToEight() async {
        let model = FakeModel((1...LocalPresentationInterview.maxQuestions).map { turn(next: "ask", question: "Pergunta \($0)?") } + [understood])
        let flow = await start(model)
        for number in 1...LocalPresentationInterview.maxQuestions {
            guard case .asking(_, number + 1) = flow.step else { return #expect(Bool(false), "\(flow.step)") }
            await flow.answer("sim")
        }
        guard case .concluded = flow.step else { return #expect(Bool(false), "\(flow.step)") }
        #expect(model.requests.count == LocalPresentationInterview.maxQuestions + 1, "the questions and the summary")
    }

    @Test func stopsWhenTheModelSaysItKnowsEnough() async {
        let sure = #"{"audienceKnown":"yes","goalKnown":"yes","pointsKnown":"yes","next":"ask","question":"Mais?","options":[]}"#
        let flow = await start(FakeModel([.success(sure), understood]))
        #expect(flow.step == .concluded(approved()))
    }

    @Test func theSameQuestionIsNotAskedTwice() async {
        let flow = await start(FakeModel([turn(next: "ask"), turn(next: "ask"), understood]))
        await flow.answer("Pais")
        guard case .concluded = flow.step else { return #expect(Bool(false), "\(flow.step)") }
    }

    @Test func unreadableAnswersDontStopThePerson() async {
        let flow = await start(FakeModel((1...4).map { _ in .success("{") }))
        #expect(flow.step == .concluded(approved(title: request.source, brief: request.source)), "the person can still write it")
    }

    @Test func saysWhenTheModelIsAway() async {
        let flow = await start(FakeModel([]))
        guard case .failed = flow.step else { return #expect(Bool(false), "\(flow.step)") }
    }

    @Test func thePresentationIsTheOneThePersonApproved() async throws {
        var approved = approved(title: "Título meu", brief: "Fala de 12 canteiros.")
        #expect(approved.context.contains("Título meu\nFala de 12 canteiros."))
        #expect(!approved.texts.contains("Fala de 12 canteiros."), "the figures of the model aren't the person's")
        approved.isBriefChanged = true
        #expect(approved.texts.contains("Fala de 12 canteiros."))
        let deck = try await PresentationGenerator(ai: FakeModel([.success(noCount), .success(outline)]), catalog: catalog)
            .outline(approved, id: "d")
        #expect(deck.title == "Título meu" && deck.slides[0].title == "Título meu")
        #expect(try JSONDecoder().decode(PresentationRequest.self, from: JSONEncoder().encode(approved)) == approved)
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

    @Test func thePresentationsSavedBeforeAreAtTheTopLevel() throws {
        let folder = URL.temporaryDirectory.appending(path: "local-presentations-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "old"), withIntermediateDirectories: true)
        try Data(#"{"request":{"source":"Horta"},"createdAt":1000}"#.utf8).write(to: folder.appending(path: "old/info.json"))
        let library = LocalPresentations(folder: folder, aiTasks: AiTasks())
        let old = try #require(library["old"])
        #expect(old.folderId == LocalPresentations.rootFolder && !old.isFavorite && old.updatedAt == old.createdAt)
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

/// A picture as a camera writes it, with where it was taken.
private func photo(width: Int, height: Int, alpha: Bool = false) throws -> Data {
    let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue
    ))
    let output = NSMutableData()
    let type: UTType = alpha ? .png : .jpeg
    let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
    let gps = [kCGImagePropertyGPSLatitude: 38.7, kCGImagePropertyGPSLatitudeRef: "N"] as CFDictionary
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return output as Data
}

private func properties(_ data: Data) throws -> [CFString: Any] {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

@Suite final class EditingTests {
    private let folder = URL.temporaryDirectory.appending(path: "local-presentations-\(UUID().uuidString)")
    private let tasks = AiTasks()
    private let library: LocalPresentations
    private let id = "p1"

    init() throws {
        let files = PresentationFiles(folder: folder)
        let slides = [
            Slide(id: "s1", layout: "cover", status: .ready, fields: [.init("title", "Horta")]),
            Slide(id: "s2", layout: "bullets", status: .ready, fields: [.init("title", "Plano"), .init("point1", "a"), .init("point2", "b"), .init("point3", "c")]),
            Slide(id: "s3", layout: "timeline", status: .failed, fields: [.init("title", "Passos")]),
        ]
        try files.save(LocalPresentation(
            id: id, info: .init(request: request, createdAt: .now),
            deck: Deck(id: id, title: "Horta", language: "pt", theme: .init(id: "mono"), slides: slides)
        ))
        library = LocalPresentations(folder: folder, aiTasks: tasks)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private var slides: [Slide] { library[id]?.deck?.slides ?? [] }
    private var saved: Deck? { LocalPresentations(folder: folder, aiTasks: tasks)[id]?.deck }
    private var assets: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "\(id)/assets").path)) ?? []
    }

    @Test func eachChangeIsSaved() {
        library.setText("novo", key: "point2", slide: "s2", of: id)
        library.setTheme("aurora", of: id)
        library.moveSlide("s2", by: -1, of: id)
        library.moveSlide("s2", by: -1, of: id)
        library.removeSlide("s1", of: id)
        #expect(saved == library[id]?.deck)
        #expect(saved?.theme.id == "aurora")
        #expect(slides.map(\.id) == ["s2", "s3"])
        #expect(texts(slides[0])["point2"] == "novo")
        library.removeSlide("s2", of: id)
        library.removeSlide("s3", of: id)
        #expect(slides.count == 1, "the last slide stays")
    }

    @Test func textsAreAddedUpToWhatTheLayoutHolds() {
        #expect(library.missingKeys(of: slides[0]) == ["subtitle"])
        library.addText(to: "s2", of: id)
        #expect(slides[1].fields.last?.key == "point4")
        #expect(library.missingKeys(of: slides[1]).isEmpty)
        library.addText(to: "s3", of: id)
        #expect(slides[2].fields.map(\.key) == ["title", "step1Label", "step1Text"])
        library.setText("Cavar", key: "step1Text", slide: "s3", of: id)
        #expect(slides[2].status == .ready, "written by hand")
    }

    @Test func imagesAreMadeSmallerAndForgetWhereTheyWereTaken() throws {
        let original = try photo(width: 4000, height: 1000)
        #expect(try properties(original)[kCGImagePropertyGPSDictionary] != nil)
        let kept = try properties(SlideImageFile(original).data)
        #expect(kept[kCGImagePropertyPixelWidth] as? Int == 2560)
        #expect(kept[kCGImagePropertyGPSDictionary] == nil)
        let small = try SlideImageFile(photo(width: 40, height: 10, alpha: true))
        #expect(try properties(small.data)[kCGImagePropertyPixelWidth] as? Int == 40)
        #expect(small.name.hasSuffix(".png"), "keeps what is transparent")
        #expect(throws: UnreadableImage.self) { try SlideImageFile(Data("<svg onload='x'/>".utf8)) }
    }

    @Test func anImageIsReplacedRemovedAndExported() throws {
        try library.setImage(photo(width: 40, height: 30), slide: "s2", of: id)
        library.setImagePlace(.background, slide: "s2", of: id)
        let first = try #require(slides[1].image)
        try library.setImage(photo(width: 50, height: 30), slide: "s2", of: id)
        let second = try #require(slides[1].image)
        #expect(second.place == .background)
        #expect(first.name != second.name)
        library.undo(id)
        #expect(slides[1].image == first && assets.contains(first.name))
        library.redo(id)
        #expect(slides[1].image == second)
        #expect(String(decoding: try library.export(id), as: UTF8.self).contains("data:image\\/jpeg;base64,"))
        #expect(saved != nil && assets == [second.name], "starting again deletes the unused ones")
        library.removeImage(slide: "s2", of: id)
        #expect(saved != nil && assets.isEmpty && slides[1].image == nil)
    }

    @Test func everyChangeCanBeUndoneAndMadeAgain() throws {
        var decks = [try #require(library[id]?.deck)]
        #expect(!library.canUndo(id))
        let changes: [() -> Void] = [
            { self.library.setText("novo", key: "point2", slide: "s2", of: self.id) },
            { self.library.setTheme("aurora", of: self.id) },
            { self.library.addText(to: "s2", of: self.id) },
            { self.library.moveSlide("s2", by: -1, of: self.id) },
            { self.library.removeSlide("s2", of: self.id) },
            { self.library.setText("Cavar", key: "title", slide: "s3", of: self.id) },
            { self.library.setTitle("Outra", of: self.id) },
        ]
        for change in changes {
            change()
            decks.append(try #require(library[id]?.deck))
        }
        for deck in decks.dropLast().reversed() {
            library.undo(id)
            #expect(library[id]?.deck == deck)
        }
        #expect(!library.canUndo(id) && saved == decks[0])
        for deck in decks.dropFirst() {
            library.redo(id)
            #expect(library[id]?.deck == deck)
        }
        #expect(!library.canRedo(id))
        library.undo(id)
        library.setTheme("paper", of: id)
        #expect(!library.canRedo(id), "a new change ends what could be made again")
    }

    @Test func typingIsUndoneTogether() throws {
        for text in ["n", "no", "nov"] { library.setText(text, key: "point1", slide: "s2", of: id) }
        library.setText("x", key: "point2", slide: "s2", of: id)
        library.undo(id)
        #expect(texts(slides[1])["point1"] == "nov")
        library.undo(id)
        #expect(texts(slides[1])["point1"] == "a" && !library.canUndo(id))

        let deck = try #require(library[id]?.deck)
        var history = EditHistory()
        let start = ContinuousClock.now
        history.add(before: deck, after: deck, typing: "t", now: start)
        history.add(before: deck, after: deck, typing: "t", now: start + .seconds(1))
        #expect(history.undos.count == 1)
        history.add(before: deck, after: deck, typing: "t", now: start + .seconds(5))
        #expect(history.undos.count == 2, "after a pause")
    }

    @Test func undoingKeepsWhatTheModelWroteSince() async {
        library.setText("Outro", key: "title", slide: "s3", of: id)
        library.moveSlide("s3", by: -1, of: id)
        library.resume(id, ai: FakeModel([.success(steps)])) { _ in }
        await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix)
        library.undo(id)
        library.undo(id)
        #expect(slides.map(\.id) == ["s1", "s2", "s3"])
        #expect(slides[2].title == "Passos")
        #expect(slides[2].status == .ready && texts(slides[2])["step1Text"] == "Cavar")
    }

    @Test func knowsHowMuchFits() {
        let timeline = Slide(id: "x", layout: "timeline", status: .ready, fields: [])
        #expect(library.limit(of: "title", in: timeline) == 60)
        #expect(library.limit(of: "step3Label", in: timeline) == 22)
        #expect(library.limit(of: "step3Text", in: timeline) == 80)
        #expect(library.limit(of: "point4", in: slides[1]) == 90)
        #expect(library.limit(of: "other", in: timeline) == nil)
    }

    @Test func rewritingKeepsTheOldTextsWhenItFails() async {
        let before = slides[1]
        library.rewrite("s2", asking: "mais curto", of: id, ai: FakeModel([.success("{"), .success("{")]))
        #expect(library.isRewriting("s2", of: id))
        await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix)
        #expect(slides[1] == before)
        #expect(library.editFailures[id] != nil)
        #expect(!library.isRewriting("s2", of: id))

        let model = FakeModel([.success(#"{"point":["x","y","z"]}"#)])
        library.rewrite("s2", asking: "mais curto", of: id, ai: model)
        await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix)
        #expect(texts(slides[1])["point1"] == "x")
        library.undo(id)
        #expect(slides[1] == before)
        #expect(model.requests[0].prompt.contains("mais curto"))
        #expect(library.editFailures[id] == nil)
    }

    @Test func aNewSlideGoesAfterTheOneChosen() async {
        let model = FakeModel([.success(#"{"layout":"bullets","title":"Custos"}"#), .success(#"{"point":["x","y","z"]}"#)])
        library.addSlide("quanto custa", after: "s1", of: id, ai: model)
        await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix)
        #expect(slides.map(\.title) == ["Horta", "Custos", "Plano", "Passos"])
        #expect(Set(slides.map(\.id)).count == 4)
    }

    @Test func editsMadeWhileTheModelWritesAreKept() async {
        // The person changes things between the question to the model and its answer.
        final class Meddling: StructuredGenerating {
            let act: () -> Void
            init(_ act: @escaping () -> Void) { self.act = act }
            func generate(_ request: StructuredRequest) async throws -> Data {
                act()
                return Data(steps.utf8)
            }
            func prewarm() async {}
        }
        let library = library, id = id
        library.resume(id, ai: Meddling {
            library.setText("Outro título", key: "title", slide: "s3", of: id)
            library.setText("mudou", key: "point1", slide: "s2", of: id)
            library.removeSlide("s1", of: id)
        }) { _ in }
        await tasks.waitUntilDone(prefix: LocalPresentations.taskPrefix)
        #expect(slides.map(\.id) == ["s2", "s3"])
        #expect(texts(slides[0])["point1"] == "mudou")
        #expect(slides[1].title == "Outro título")
        #expect(slides[1].status == .ready && texts(slides[1])["step1Text"] == "Cavar")
    }
}

#if os(macOS)
@Suite struct SlidesServerTests {
    private let deck = Deck(
        id: "d1", title: "Horta", language: "pt", theme: .init(id: "mono"),
        slides: [Slide(id: "s1", layout: "cover", status: .ready, fields: [.init("title", "Linha\nnova")], image: .init(src: "assets/a.jpg", alt: "", place: .side))]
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
        server.asset = { name, _ in name == "a.jpg" ? Data("jpg".utf8) : Data("secret".utf8) }
        func status(_ path: String, host: String? = nil, method: String = "GET") -> SlidesServer.Answer {
            server.respond(to: HTTPRequest(method: method, path: path, headers: ["host": host ?? "127.0.0.1:\(port)"]))
        }
        let missing = SlidesServer.Answer.data(httpResponse(status: 404))
        for path in ["/", "/wrong/d1/", "/\(server.token)/d2/", "/\(server.token)/d1/catalog.json",
                     "/\(server.token)/d1/assets/b.jpg", "/\(server.token)/d1/assets/..", "/\(server.token)/d1/../../x", "/\(server.token)/d1/..%2f..%2fx", "/\(server.token)/../"] {
            #expect(status(path) == missing, "\(path)")
        }
        guard case .data(let image) = status("/\(server.token)/d1/assets/a.jpg") else { return #expect(Bool(false)) }
        #expect(String(decoding: image, as: UTF8.self).contains("Content-Type: image/jpeg"))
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

    @Test(arguments: [
        "Board review to approve hiring 5 engineers, for the board. Revenue grew 12 percent, churn fell from 4 to 3 percent, the app is 7 weeks late. A customer, Marta Dias, told us: \"I would pay double if it worked offline\".",
        "Why a small bakery should bake at night instead of in the morning, for its owners, to convince them to try it for a month",
    ]) func usesTheLayouts(source: String) async throws {
        let ai = OllamaStructured(api: OllamaAPI(baseURL: OllamaAPI.defaultURL), model: ProcessInfo.processInfo.environment["LIVE_OLLAMA_MODEL"] ?? "")
        let generator = PresentationGenerator(ai: ai, catalog: catalog)
        let request = PresentationRequest(source: source)
        let deck = try await generator.outline(request, id: "d")
        print("LIVE", deck.slides.map { "\($0.layout): \($0.title)" })
        for slide in deck.slides where !["cover", "bullets", "timeline", "closing"].contains(slide.layout) {
            let written = try await generator.write(slide, of: deck, request: request)
            print("LIVE  ", slide.layout, "->", written.layout, written.status, written.fields.dropFirst().map(\.text))
            #expect(written.status == .ready)
        }
    }

    @Test func rewritesAndAddsASlide() async throws {
        let ai = TimedModel(OllamaStructured(api: OllamaAPI(baseURL: OllamaAPI.defaultURL), model: ProcessInfo.processInfo.environment["LIVE_OLLAMA_MODEL"] ?? ""))
        let generator = PresentationGenerator(ai: ai, catalog: try SlidesFramework.bundled.catalog())
        let request = PresentationRequest(source: "Why small coffee shops should start a loyalty program, for shop owners")
        let bullets = Slide(id: "s2", layout: "bullets", status: .ready, fields: [
            .init("title", "Why regulars matter"), .init("point1", "They come on slow days"), .init("point2", "They bring friends"), .init("point3", "They give feedback"),
        ])
        let deck = Deck(id: "d", title: "Turn visitors into regulars", language: "en", theme: .init(id: "paper"), slides: [
            Slide(id: "s1", layout: "cover", status: .ready, fields: [.init("title", "Turn visitors into regulars")]), bullets,
        ])
        let rewritten = try await generator.write(bullets, of: deck, request: request, wish: "Talk about rainy days and birthdays")
        print("LIVE rewritten:", rewritten.fields.map(\.text))
        #expect(rewritten.status == .ready)
        let planned = try #require(try await generator.plan("the three steps to launch, one per week", after: "s2", of: deck, request: request))
        let added = try await generator.write(planned, of: deck, request: request, wish: "the three steps to launch, one per week")
        print("LIVE added:", added.layout, added.fields.map(\.text))
        #expect(added.status == .ready)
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
