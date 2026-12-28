import Foundation
import Observation
import WrAI

/// The presentations made on this Mac, of one workspace: makes them as AI tasks, keeps them, and
/// shows them in the browser. Nothing here uses the network beyond this computer.
@Observable
public final class LocalPresentations {
    public private(set) var presentations: [LocalPresentation] = []
    public let themes: [SlideCatalog.Theme]
    /// Why the last work on a presentation ended early.
    public private(set) var failures: [String: String] = [:]
    /// The presentations a browser has loaded since their last work began.
    public private(set) var shown: Set<String> = []

    @ObservationIgnored private let files: PresentationFiles
    @ObservationIgnored private let framework: SlidesFramework
    @ObservationIgnored private let catalog: SlideCatalog?
    @ObservationIgnored private let aiTasks: AiTasks
    /// The last AI task of each presentation.
    @ObservationIgnored private var tasks: [String: String] = [:]
    @ObservationIgnored private lazy var server = {
        let server = SlidesServer(framework: framework) { [weak self] id in self?[id]?.deck }
        server.onShown = { [weak self] id in self?.shown.insert(id) }
        return server
    }()

    public init(folder: URL, aiTasks: AiTasks, framework: SlidesFramework = .bundled) {
        files = PresentationFiles(folder: folder)
        self.framework = framework
        self.aiTasks = aiTasks
        catalog = try? framework.catalog()
        themes = catalog?.themes ?? []
        presentations = files.all()
    }

    // MARK: - Making

    static let taskPrefix = "local-presentation-"

    public func isWorking(on id: String) -> Bool { aiTasks.isActive(prefix: Self.taskPrefix + id) }

    /// Makes a presentation in the background. `open` is given its address once there is an
    /// outline: the page fills in as the slides are written.
    @discardableResult
    public func create(_ request: PresentationRequest, ai: any StructuredGenerating, open: @escaping (URL) -> Void) throws -> String {
        let presentation = LocalPresentation(
            id: UUID().uuidString.lowercased(),
            info: .init(request: request, createdAt: .now)
        )
        try files.save(presentation)
        presentations.insert(presentation, at: 0)
        work(on: presentation.id, ai: ai, open: open)
        return presentation.id
    }

    /// Writes what is missing: after quitting, cancelling, or slides that failed.
    public func resume(_ id: String, ai: any StructuredGenerating, open: @escaping (URL) -> Void) {
        guard !isWorking(on: id) else { return }
        if var deck = self[id]?.deck {
            for index in deck.slides.indices where deck.slides[index].status == .failed {
                deck.slides[index].status = .pending
            }
            update(id, deck)
        }
        work(on: id, ai: ai, open: open)
    }

    private func work(on id: String, ai: any StructuredGenerating, open: @escaping (URL) -> Void) {
        // A new id each time: a task that just failed stays in the list for a while.
        let task = "\(Self.taskPrefix)\(id)-\(UUID().uuidString)"
        tasks[id] = task
        failures[id] = nil
        shown.remove(id)
        aiTasks.enqueue(id: task, description: String(localized: "Creating a presentation")) { [weak self] in
            guard let self else { return nil }
            let failure = await result(of: id, ai: ai, open: open) { self.aiTasks.updateDescription(task, $0) }
            failures[id] = failure
            return failure
        }
    }

    /// Why it isn't complete, in words for the person; nil when it is, or was cancelled.
    private func result(
        of id: String,
        ai: any StructuredGenerating,
        open: (URL) -> Void,
        progress: (String) -> Void
    ) async -> String? {
        do {
            return try await make(id, ai: ai, open: open, progress: progress)
        } catch is CancellationError {
            return nil
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch is URLError {
            return String(localized: "The local AI can't be reached. Is Ollama running?")
        } catch let error as StructuredAnswerError {
            return String(localized: "The local AI couldn't plan this presentation. Try again, or with another model.") + " " + error.reason
        } catch {
            return error.localizedDescription
        }
    }

    /// Why it isn't complete, nil when it is.
    private func make(
        _ id: String,
        ai: any StructuredGenerating,
        open: (URL) -> Void,
        progress: (String) -> Void
    ) async throws -> String? {
        guard let catalog, let request = self[id]?.info.request else {
            return String(localized: "The presentation could not be created.")
        }
        let generator = PresentationGenerator(ai: ai, catalog: catalog)
        if self[id]?.deck == nil {
            progress(String(localized: "Planning the presentation"))
            update(id, try await generator.outline(request, id: id))
        }
        #if os(macOS)
        if let url = try? await url(for: id) { open(url) }
        #endif

        for index in self[id]?.deck?.slides.indices ?? 0..<0 {
            // Read again each time: it may have been deleted meanwhile.
            guard var deck = self[id]?.deck else { return nil }
            guard deck.slides[index].status == .pending else { continue }
            progress(String(localized: "Writing slide \(index + 1) of \(deck.slides.count): \(deck.title)"))
            deck.slides[index] = try await generator.write(deck.slides[index], of: deck, request: request)
            update(id, deck)
        }
        guard let deck = self[id]?.deck, !deck.isFinished else { return nil }
        let failed = deck.slides.filter { $0.status == .failed }.count
        return String(localized: "\(failed) slides could not be written. Continue the presentation to try them again.")
    }

    // MARK: - Reading and changing

    public subscript(id: String) -> LocalPresentation? { presentations.first { $0.id == id } }

    private func update(_ id: String, _ deck: Deck) {
        guard let index = presentations.firstIndex(where: { $0.id == id }) else { return }
        presentations[index].deck = deck
        // A failed write costs only what is made again after quitting.
        try? files.save(presentations[index])
        server.changed(deck)
    }

    public func delete(_ id: String) throws {
        if let task = tasks.removeValue(forKey: id) { aiTasks.cancel(task) }
        try files.delete(id)
        presentations.removeAll { $0.id == id }
    }

    /// The presentation as one HTML file.
    public func export(_ id: String) throws -> Data {
        guard let deck = self[id]?.deck else { throw CocoaError(.fileNoSuchFile) }
        return try framework.export(deck)
    }

    #if os(macOS)
    /// Where to open the presentation, while the app runs.
    public func url(for id: String) async throws -> URL {
        try await server.url(for: id)
    }
    #endif
}
