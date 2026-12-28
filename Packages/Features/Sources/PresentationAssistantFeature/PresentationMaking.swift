import Foundation
import WrInterview
import WrModels
import WrPresentations

/// An AI that can make a presentation. The wizard is the same for all of them: the first question,
/// the AI's own, the title and description to approve, then the making.
public protocol PresentationMaking: AnyObject {
    var ai: PresentationAi { get }
    /// What to do before it can be used; nil when it is ready.
    var setup: String? { get }
    /// Called when the person picks it.
    func prepare() async
    /// Why it can't take an answer; nil when it can.
    func refusal(of answer: String, isFirst: Bool) -> String?
    /// Another question, or the presentation the AI understood.
    func next(answers: [InterviewAnswer]) async throws -> InterviewTurn<PresentationBrief>
    /// Makes what the person approved. `onStage` is told what it is doing.
    func make(
        _ brief: PresentationBrief,
        answers: [InterviewAnswer],
        folderId: String?,
        onStage: @escaping (String) -> Void
    ) async throws -> MadePresentation
}

/// The presentation a wizard ended with.
public struct MadePresentation: Equatable, Identifiable {
    public let id: String
    public let title: String
    /// What to know about it, under the title.
    let note: String?
    /// It is in the browser already.
    let isOpen: Bool
    /// Where to open it; nil when it can't be opened now.
    let link: () async -> URL?

    public static func == (a: MadePresentation, b: MadePresentation) -> Bool { a.id == b.id && a.title == b.title }
}

/// The AI of the workspace, through the backend.
final class CloudPresentationMaker: PresentationMaking {
    let ai = PresentationAi.cloud
    let setup: String? = nil
    private let interview: any PresentationInterviewAPI
    private let generator: any BriefPresentationGenerating
    private let languages: () -> [String]

    init(
        interview: any PresentationInterviewAPI,
        generator: any BriefPresentationGenerating,
        languages: @escaping () -> [String] = { Locale.preferredLanguages }
    ) {
        self.interview = interview
        self.generator = generator
        self.languages = languages
    }

    func prepare() async {}

    func refusal(of answer: String, isFirst: Bool) -> String? {
        answer.count > InterviewFlow<PresentationBrief>.maxAnswerLength
            ? String(localized: "This text is too long. Shorten it.") : nil
    }

    func next(answers: [InterviewAnswer]) async throws -> InterviewTurn<PresentationBrief> {
        try await interview.next(answers: answers, languages: languages())
    }

    func make(
        _ brief: PresentationBrief,
        answers: [InterviewAnswer],
        folderId: String?,
        onStage: @escaping (String) -> Void
    ) async throws -> MadePresentation {
        onStage(WebPresentationJob.stageText(""))
        let made = try await generator.generatePresentation(title: brief.title, brief: brief.brief, folderId: folderId) {
            onStage(WebPresentationJob.stageText($0))
        }
        return MadePresentation(
            id: made.id,
            title: made.title,
            note: made.isPublished ? nil
                : String(localized: "Only the members of the workspace can open it, until you share it from the documents menu."),
            isOpen: false,
            // A private presentation opens with a temporary link, asked for each time.
            link: { [generator] in (try? await generator.link(for: made)).flatMap { URL(string: $0) } }
        )
    }
}
