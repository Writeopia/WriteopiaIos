import Foundation
import WrModels
import WrNetwork

/// Opening a presentation, and who can: only the members of its workspace, until it is published.
public protocol WebPresentationSharing: AnyObject {
    /// Where to open the presentation: its public link, or while it is private a temporary one,
    /// for this person only and not to be kept.
    func link(for presentation: WebPresentation) async throws -> String
    /// Makes the presentation public at its link, or private again.
    func setPublished(id: String, published: Bool) async throws -> WebPresentation
    /// Who may open the presentation. The two changes answer it as it is afterwards.
    func access(id: String) async throws -> ItemAccess
    /// Shares it with the person of `email`, outside the workspace, who gets an invitation.
    func share(id: String, email: String) async throws -> ItemAccess
    func removeAccess(id: String, personId: String) async throws -> ItemAccess
}

public extension WebPresentationSharing {
    /// What an API without a backend can do: open a public presentation.
    func link(for presentation: WebPresentation) async throws -> String {
        guard presentation.isPublished else { throw WebPresentationError("The presentation could not be opened. Please try again.") }
        return presentation.url
    }

    func setPublished(id: String, published: Bool) async throws -> WebPresentation {
        throw WebPresentationError("The presentation could not be changed.")
    }

    func access(id: String) async throws -> ItemAccess {
        throw WebPresentationError("The presentation could not be shared. Please try again.")
    }

    func share(id: String, email: String) async throws -> ItemAccess {
        throw WebPresentationError("The presentation could not be shared. Please try again.")
    }

    func removeAccess(id: String, personId: String) async throws -> ItemAccess {
        throw WebPresentationError("The presentation could not be shared. Please try again.")
    }
}

/// Keeping the presentations Claude Code writes as web pages. Abstracted so Claude Code's tools
/// can be tested offline.
public protocol WebPresentationPublishing: WebPresentationSharing {
    /// Saves `html`, private; with `presentationId`, replaces that presentation's page, which stays
    /// private or public at the same link. `folderId` is the folder whose documents menu shows it; nil keeps the folder of a
    /// presentation made before (the top level for a new one).
    func publish(documentId: String, title: String, html: String, presentationId: String?, folderId: String?) async throws -> WebPresentation
    func presentations(ofDocument documentId: String) async throws -> [WebPresentation]
    /// Every presentation of the workspace, for the documents menu.
    func workspacePresentations() async throws -> [WebPresentation]
    /// Moves the presentation to `folderId` and/or sets the person's `favorite`, without its page.
    /// Throws `APIError.notFound` when the workspace has no such presentation.
    func update(id: String, folderId: String?, favorite: Bool?) async throws -> WebPresentation
    /// Deletes the presentation: a public link stops working.
    func delete(id: String) async throws
}

/// Editing the texts of a presentation made by the cloud AI: its page keeps them in a content
/// block, so changing them only replaces that block and republishes the page at the same link.
public protocol WebPresentationEditing: WebPresentationSharing {
    /// The texts of the presentation; nil when its page can't be edited in the app (written by
    /// Claude Code, or made before editing existed).
    func content(id: String) async throws -> WebPresentationContent?
    /// Sends new texts (the same slides and fields, in the same order) and answers the
    /// presentation republished at the same link.
    func updateContent(id: String, content: WebPresentationContent) async throws -> WebPresentation
    /// Every change of the edit screen at once: `slides` is the presentation as it should end up
    /// (kept slides with their texts, new ones with how they should look, removed ones left out).
    /// The cloud AI changes the page and the backend republishes it at the same link once it
    /// checked the page has exactly these slides. It runs in the background (a job); `onStage` is
    /// told each stage. The texts must be read again afterwards.
    func editSlides(
        id: String,
        slides: [EditedSlide],
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation
}

/// One slide of the presentation as the person left it (`EditedSlideApi` in Kotlin): a kept slide
/// (`id` and all its `fields`) or a new one (no `id`; `instruction`, blank: the AI chooses).
public struct EditedSlide: Encodable, Equatable, Sendable {
    public var id: String?
    public var fields: [WebPresentationField]
    public var instruction: String?

    public static func kept(_ slide: WebPresentationSlide) -> EditedSlide {
        EditedSlide(id: slide.id, fields: slide.fields, instruction: nil)
    }

    public static func new(instruction: String) -> EditedSlide {
        EditedSlide(id: nil, fields: [], instruction: instruction)
    }

    private enum CodingKeys: String, CodingKey { case id, fields, instruction }

    // Like the Compose app: a kept slide sends its id and fields, a new one only its instruction.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let id {
            try container.encode(id, forKey: .id)
            try container.encode(fields, forKey: .fields)
        } else {
            try container.encode(instruction ?? "", forKey: .instruction)
        }
    }
}

/// The presentation button of the editor with the cloud AI: the backend has the AI write a deck of
/// the document as a web page and keeps it, private, in the folder of the document. It works in the
/// background (a job), and `onStage` is told each stage it goes through (`WebPresentationJob.Status`).
public protocol WebPresentationGenerating: WebPresentationSharing {
    /// The page made, private. The document must be on the backend (synced).
    func generatePresentation(documentId: String, onStage: @escaping (String) -> Void) async throws -> WebPresentation

    /// The same, telling `onStarted` the id of the job once the backend took it, so it can be
    /// stopped with `cancelPresentationJob`.
    func generatePresentation(
        documentId: String,
        onStarted: @escaping (String) -> Void,
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation

    /// Asks the backend to stop the job: it leaves nothing, unless it was saving the page already.
    func cancelPresentationJob(id: String) async throws
}

public extension WebPresentationGenerating {
    func generatePresentation(documentId: String) async throws -> WebPresentation {
        try await generatePresentation(documentId: documentId, onStage: { _ in })
    }

    func generatePresentation(
        documentId: String,
        onStarted: @escaping (String) -> Void,
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation {
        try await generatePresentation(documentId: documentId, onStage: onStage)
    }

    func cancelPresentationJob(id: String) async throws {}
}

/// Makes a presentation from a brief, with no document behind it: what the presentation
/// assistant concluded (`POST .../web-presentations/generate`, `generateFromBrief` in Kotlin).
public protocol BriefPresentationGenerating: WebPresentationSharing {
    /// The page made, private, in `folderId` (the top level when nil).
    func generatePresentation(
        title: String,
        brief: String,
        folderId: String?,
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation
}

/// The making of a presentation by the cloud AI, as the backend reports it (`WebPresentationJobApi`
/// in Kotlin): `presentation` is set once it is `done`, `error` once it `failed`.
public struct WebPresentationJob: Decodable, Equatable, Sendable {
    public var id: String
    public var documentId: String
    public var status: String
    public var presentation: WebPresentation?
    public var error: String?

    /// The stages, in order; `done` and `failed` are final. A status the app doesn't know is a
    /// stage still in progress.
    public enum Status {
        public static let queued = "queued"
        public static let planning = "planning"
        public static let writing = "writing"
        public static let checking = "checking"
        public static let fixing = "fixing"
        public static let publishing = "publishing"
        public static let done = "done"
        public static let failed = "failed"
    }

    public var isFinal: Bool { status == Status.done || status == Status.failed }

    /// What the editor shows while the job runs; the same texts as the Compose app.
    public static func stageText(_ status: String) -> String {
        switch status {
        case Status.queued: "Starting…"
        case Status.planning: "Planning the presentation…"
        case Status.writing: "Writing the page…"
        case Status.checking: "Checking how it looks…"
        case Status.fixing: "Fixing what didn't look right…"
        case Status.publishing: "Saving…"
        default: "Working…"
        }
    }
}

/// The presentations written as web pages of an online workspace: the backend keeps each
/// page private, and public too while it is published. Mirrors `WebPresentationsApi.kt`: the errors read the
/// same, since Claude Code is told them.
public final class WebPresentationsAPI: WebPresentationPublishing, WebPresentationGenerating, BriefPresentationGenerating, WebPresentationEditing {
    private let client: APIClient
    private let workspaceId: String
    /// Waits between two reads of a job; replaced in tests so they don't wait.
    private let sleep: (Duration) async throws -> Void
    /// The time, to give up on a job that takes too long; replaced in tests.
    private let now: () -> Date

    public init(
        client: APIClient,
        workspaceId: String,
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping () -> Date = Date.init
    ) {
        self.client = client
        self.workspaceId = workspaceId
        self.sleep = sleep
        self.now = now
    }

    /// How often a job is read, and for how long before giving up on it.
    static let pollInterval: Duration = .seconds(2)
    static let pollLimit: TimeInterval = 6 * 60
    /// Reads of a job that may fail in a row (offline, a 5xx) before giving up.
    static let pollFailuresAllowed = 3

    private var base: String { "api/docs/workspace/\(workspaceId)" }

    private struct PublishBody: Encodable {
        var title: String
        var html: String
        var presentationId: String?
        var folderId: String?
    }

    private struct PublishResponse: Decodable {
        var presentation: WebPresentation?
        var error: String?
    }

    private struct ListResponse: Decodable {
        var presentations: [WebPresentation]
    }

    public func publish(documentId: String, title: String, html: String, presentationId: String?, folderId: String?) async throws -> WebPresentation {
        let response: PublishResponse = try await translated(presentationId: presentationId) {
            try await client.send(
                .post,
                "\(base)/document/\(documentId)/web-presentations",
                body: PublishBody(title: title, html: html, presentationId: presentationId, folderId: folderId)
            )
        }
        guard let presentation = response.presentation else {
            throw WebPresentationError(response.error ?? "The presentation could not be saved.")
        }
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    private struct GenerateBody: Encodable {
        var folderId: String?
    }

    /// Starts the job, then reads it every `pollInterval` until it is done or failed. Cancelling
    /// the task stops the reading; the job goes on on the backend, and its page shows in the
    /// documents menu if it finishes.
    public func generatePresentation(documentId: String, onStage: @escaping (String) -> Void) async throws -> WebPresentation {
        try await generatePresentation(documentId: documentId, onStarted: { _ in }, onStage: onStage)
    }

    public func generatePresentation(
        documentId: String,
        onStarted: @escaping (String) -> Void,
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation {
        var job: WebPresentationJob
        let client = client
        let path = "\(base)/document/\(documentId)/web-presentations/generate"
        do {
            // Not cancelled with the caller: a job the backend takes is then known, and a cancel
            // meanwhile can stop it there (`onStarted`).
            job = try await Task {
                try await client.send(.post, path, body: GenerateBody(folderId: nil)) as WebPresentationJob
            }.value
        } catch let error as APIError {
            throw Self.translateGeneration(error)
        }
        onStarted(job.id)
        try Task.checkCancellation()

        let presentation = try await follow(job, onStage: onStage)
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    private struct BriefBody: Encodable {
        var title: String
        var brief: String
        var folderId: String?
    }

    /// Starts the job of a presentation made from a brief and follows it like
    /// `generatePresentation(documentId:onStage:)`; it counts in the same daily limit.
    public func generatePresentation(
        title: String,
        brief: String,
        folderId: String?,
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation {
        var job: WebPresentationJob
        do {
            job = try await client.send(
                .post,
                "\(base)/web-presentations/generate",
                body: BriefBody(title: title, brief: brief, folderId: folderId)
            )
        } catch let error as APIError {
            throw Self.translateGeneration(error)
        }

        let presentation = try await follow(job, onStage: onStage)
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    /// Stops the job on the backend (`POST …/web-presentation-job/{id}/cancel`). A job already
    /// saving its page still ends made, and its card comes with the next listing.
    public func cancelPresentationJob(id: String) async throws {
        let job: WebPresentationJob = try await translated(presentationId: nil) {
            try await client.send(.post, "\(base)/web-presentation-job/\(id)/cancel", body: EmptyBody())
        }
        if job.status == WebPresentationJob.Status.done {
            NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        }
    }

    /// Reads `job` every `pollInterval` until it is done (its presentation) or failed (its error).
    private func follow(_ started: WebPresentationJob, onStage: @escaping (String) -> Void) async throws -> WebPresentation {
        var job = started
        let start = now()
        var failures = 0
        onStage(job.status)
        while !job.isFinal {
            if now().timeIntervalSince(start) >= Self.pollLimit {
                throw WebPresentationError("The presentation is taking too long. It will show in the documents menu if it finishes.")
            }
            try await sleep(Self.pollInterval)
            try Task.checkCancellation()
            do {
                let read: WebPresentationJob = try await client.get("\(base)/web-presentation-job/\(job.id)")
                failures = 0
                if read.status != job.status { onStage(read.status) }
                job = read
            } catch APIError.notFound {
                throw WebPresentationError("The presentation could not be found. Please try again.")
            } catch let error as APIError where !Self.isTransient(error) {
                throw Self.translate(error, presentationId: nil)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                failures += 1
                // The same text as the Compose apps.
                if failures >= Self.pollFailuresAllowed { throw WebPresentationError("The connection was lost. Please try again.") }
            }
        }

        guard job.status == WebPresentationJob.Status.done else {
            throw WebPresentationError(job.error ?? "The AI could not make the presentation. Please try again.")
        }
        // The same text as the Compose apps for a finished job without its page.
        guard let presentation = job.presentation else {
            throw WebPresentationError("Something went wrong. Please try again.")
        }
        return presentation
    }

    private struct SlidesBody: Encodable {
        var slides: [EditedSlide]
    }

    public func editSlides(
        id: String,
        slides: [EditedSlide],
        onStage: @escaping (String) -> Void
    ) async throws -> WebPresentation {
        let job: WebPresentationJob
        do {
            job = try await client.send(
                .post,
                "\(base)/web-presentation/\(id)/slides",
                body: SlidesBody(slides: slides)
            )
        } catch let error as APIError {
            throw Self.translateSlides(error)
        }
        let presentation = try await follow(job, onStage: onStage)
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    /// The errors of starting a slide change, in the words of `WebPresentationsApi.editSlides`.
    static func translateSlides(_ error: APIError) -> Error {
        switch error {
        case .conflict(let message):
            WebPresentationError(message ?? "The slides of this presentation are being changed. Wait until that is done.")
        case .quotaExceeded:
            // The backend's daily limit of slide changes (429), whose body APIClient drops.
            WebPresentationError("You reached today's limit of slide changes. Try again tomorrow.")
        case .unexpectedStatus(503):
            WebPresentationError("The cloud AI is not available right now.")
        default:
            translateEditing(error)
        }
    }

    /// A read of a job that may work the next time: offline, a 5xx, a body that didn't decode.
    static func isTransient(_ error: APIError) -> Bool {
        switch error {
        case .offline, .decoding: true
        case .unexpectedStatus(let status): status >= 500
        default: false
        }
    }

    /// The texts of the backend (`WebPresentationsRouting.kt`), which `APIClient` doesn't read
    /// back for these statuses, and those of `WebPresentationsApi.generate` in the Compose apps.
    static func translateGeneration(_ error: APIError) -> Error {
        switch error {
        case .notFound:
            WebPresentationError("The document was not found on the server. Sync it and try again.")
        case .unexpectedStatus(503):
            WebPresentationError("The cloud AI is not available right now.")
        case .unexpectedStatus(504):
            WebPresentationError("The AI took too long to write the slides. Please try again.")
        case .unexpectedStatus(500):
            WebPresentationError("The AI could not make the presentation. Please try again.")
        case .quotaExceeded:
            // The backend's daily limit of presentations (429).
            WebPresentationError("You reached today's limit of presentations. Try again tomorrow.")
        default:
            translate(error, presentationId: nil)
        }
    }

    private struct ContentResponse: Decodable {
        var editable: Bool?
        var content: WebPresentationContent?
        var presentation: WebPresentation?
        var error: String?
    }

    private struct ContentBody: Encodable {
        var content: WebPresentationContent
    }

    public func content(id: String) async throws -> WebPresentationContent? {
        let response: ContentResponse
        do {
            response = try await client.get("\(base)/web-presentation/\(id)/content")
        } catch let error as APIError {
            throw Self.translateEditing(error)
        }
        guard response.editable == true, let content = response.content else { return nil }
        return content
    }

    public func updateContent(id: String, content: WebPresentationContent) async throws -> WebPresentation {
        let response: ContentResponse
        do {
            response = try await client.send(.put, "\(base)/web-presentation/\(id)/content", body: ContentBody(content: content))
        } catch let error as APIError {
            throw Self.translateEditing(error)
        }
        guard let presentation = response.presentation else {
            throw WebPresentationError(response.error ?? Self.updateFailed)
        }
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    static let updateFailed = "The presentation could not be updated. Please try again."

    /// The errors of reading and updating the texts, in the words of the Compose app.
    static func translateEditing(_ error: APIError) -> Error {
        switch error {
        case .notFound:
            WebPresentationError("The presentation was not found. It may have been deleted.")
        case .badRequest(let message):
            WebPresentationError(message ?? updateFailed)
        case .unauthorized, .forbidden, .unexpectedStatus(413):
            translate(error, presentationId: nil)
        default:
            error
        }
    }

    public func presentations(ofDocument documentId: String) async throws -> [WebPresentation] {
        let response: ListResponse = try await translated(presentationId: nil) {
            try await client.get("\(base)/document/\(documentId)/web-presentations")
        }
        return response.presentations
    }

    private struct UpdateBody: Encodable {
        var folderId: String?
        var favorite: Bool?
    }

    public func update(id: String, folderId: String?, favorite: Bool?) async throws -> WebPresentation {
        let response: PublishResponse = try await translated(presentationId: nil) {
            try await client.send(.put, "\(base)/web-presentation/\(id)", body: UpdateBody(folderId: folderId, favorite: favorite))
        }
        guard let presentation = response.presentation else {
            throw WebPresentationError(response.error ?? "The presentation could not be changed.")
        }
        return presentation
    }

    private struct PublishedBody: Encodable {
        var published: Bool
    }

    public func setPublished(id: String, published: Bool) async throws -> WebPresentation {
        let response: PublishResponse
        do {
            response = try await client.send(.put, "\(base)/web-presentation/\(id)", body: PublishedBody(published: published))
        } catch let error as APIError {
            throw Self.translateEditing(error)
        }
        guard let presentation = response.presentation else {
            throw WebPresentationError(response.error ?? "The presentation could not be changed.")
        }
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
        return presentation
    }

    private struct ShareBody: Encodable {
        var email: String
    }

    public func access(id: String) async throws -> ItemAccess {
        try await sharing { try await client.get("\(base)/web-presentation/\(id)/access") }
    }

    public func share(id: String, email: String) async throws -> ItemAccess {
        try await sharing {
            try await client.send(.post, "\(base)/web-presentation/\(id)/access", body: ShareBody(email: email))
        }
    }

    public func removeAccess(id: String, personId: String) async throws -> ItemAccess {
        try await sharing {
            try await client.send(
                .delete, "\(base)/web-presentation/\(id)/access/\(personId)", body: Optional<EmptyBody>.none
            )
        }
    }

    private func sharing(_ call: () async throws -> ItemAccess) async throws -> ItemAccess {
        do {
            return try await call()
        } catch APIError.quotaExceeded {
            // The backend's daily limit of invitations (429), whose body APIClient drops.
            throw WebPresentationError("You sent too many invitations today. Try again tomorrow.")
        } catch let error as APIError {
            throw Self.translateEditing(error)
        }
    }

    private struct LinkResponse: Decodable {
        var url: String
    }

    public func link(for presentation: WebPresentation) async throws -> String {
        do {
            // Asked even with a public link kept here, which another member may have unpublished.
            let response: LinkResponse = try await client.get("\(base)/web-presentation/\(presentation.id)/link")
            return response.url
        } catch APIError.notFound {
            throw Self.translateEditing(.notFound)
        } catch {
            // The kept link is only used when the backend doesn't answer.
            if presentation.isPublished, !(error is CancellationError), !Task.isCancelled { return presentation.url }
            throw (error as? APIError).map(Self.translateEditing) ?? error
        }
    }

    public func workspacePresentations() async throws -> [WebPresentation] {
        let response: ListResponse = try await translated(presentationId: nil) {
            try await client.get("\(base)/web-presentations")
        }
        return response.presentations
    }

    public func delete(id: String) async throws {
        do {
            try await translated(presentationId: nil) {
                try await client.perform(.delete, "\(base)/web-presentation/\(id)")
            }
        } catch APIError.notFound {
            // Already gone is as good as deleted.
        }
        NotificationCenter.default.post(name: .webPresentationsChanged, object: nil)
    }

    private func translated<T>(presentationId: String?, _ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch let error as APIError {
            throw Self.translate(error, presentationId: presentationId)
        }
    }

    static func translate(_ error: APIError, presentationId: String?) -> Error {
        switch error {
        case .unauthorized:
            WebPresentationError("The Writeopia session ended. Sign in again in the app.")
        case .forbidden:
            WebPresentationError("Presentations need a premium account in an online workspace.")
        case .unexpectedStatus(413):
            WebPresentationError("The page is too large (at most 3 MB).")
        case .notFound where presentationId != nil:
            WebPresentationError("No presentation with the id \(presentationId ?? "") in this workspace.")
        case .badRequest(let message):
            WebPresentationError(message ?? "The request was not valid.")
        default:
            error
        }
    }
}
