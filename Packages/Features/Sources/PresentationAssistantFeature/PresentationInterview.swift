import Foundation
import WrInterview
import WrNetwork

// The messages of `POST /api/ai/presentation-interview/next`, the same as
// `io.writeopia.app.dto.ai.PresentationInterview` of the Compose app.

struct PresentationInterviewRequest: Encodable {
    let answers: [InterviewAnswer]
    let languages: [String]
}

/// What the AI does next: one more `question` with its `options`, or, once it knows enough, the
/// `title` and `brief` of the presentation.
public struct PresentationInterviewResponse: Codable, Equatable, Sendable {
    public var question: String?
    public var options: [String]
    public var title: String?
    public var brief: String?
    public var error: String?

    public init(question: String? = nil, options: [String] = [], title: String? = nil, brief: String? = nil, error: String? = nil) {
        self.question = question
        self.options = options
        self.title = title
        self.brief = brief
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        question = try container.decodeIfPresent(String.self, forKey: .question)
        options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
        title = try container.decodeIfPresent(String.self, forKey: .title)
        brief = try container.decodeIfPresent(String.self, forKey: .brief)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }
}

/// What the presentation will be: what the AI concluded, which the person may still change.
public struct PresentationBrief: Equatable, Sendable {
    public var title: String
    public var brief: String

    public init(title: String, brief: String) {
        self.title = title
        self.brief = brief
    }

    public static let maxTitleLength = 80
    public static let maxBriefLength = 4000

    /// The backend's rule: a title of 1 to 80 characters and a brief of 1 to 4000.
    public var isValid: Bool {
        let titleLength = title.trimmingCharacters(in: .whitespacesAndNewlines).count
        let briefLength = brief.trimmingCharacters(in: .whitespacesAndNewlines).count
        return (1...Self.maxTitleLength).contains(titleLength) && (1...Self.maxBriefLength).contains(briefLength)
    }
}

/// The presentation interview with the cloud AI.
public protocol PresentationInterviewAPI {
    /// The next step: another question, or the presentation the AI understood.
    func next(answers: [InterviewAnswer], languages: [String]) async throws -> InterviewTurn<PresentationBrief>
}

/// The backend's AI service: `POST api/ai/presentation-interview/next`. Premium and quota errors
/// come back as an `InterviewError` with the words of the other apps.
public final class PresentationInterviewService: PresentationInterviewAPI {
    private let client: APIClient

    public init(client: APIClient) {
        self.client = client
    }

    public func next(answers: [InterviewAnswer], languages: [String]) async throws -> InterviewTurn<PresentationBrief> {
        let response: PresentationInterviewResponse
        do {
            response = try await client.send(
                .post,
                "api/ai/presentation-interview/next",
                body: PresentationInterviewRequest(answers: answers, languages: languages)
            )
        } catch APIError.forbidden {
            throw InterviewError(message: String(localized: "This feature is only available for premium users using an online workspace"))
        } catch APIError.quotaExceeded {
            throw InterviewError(message: String(localized: "You reached your AI quota for this month."))
        }
        if let title = response.title, let brief = response.brief {
            return .conclusion(PresentationBrief(title: title, brief: brief))
        }
        guard let question = response.question else {
            throw InterviewError(message: response.error ?? String(localized: "The assistant couldn't answer. Check your connection and try again."))
        }
        return .question(InterviewQuestion(text: question, options: response.options))
    }
}
