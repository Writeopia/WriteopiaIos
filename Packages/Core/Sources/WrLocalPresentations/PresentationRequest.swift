import Foundation
import NaturalLanguage
import WrInterview

/// What the person asked for. The model decides how many slides it takes.
public struct PresentationRequest: Codable, Equatable, Sendable {
    /// In UTF-8 bytes, which follow the tokens better than characters do across languages. More
    /// than this may not fit the model's context.
    public static let maxSourceSize = 16_000

    /// What the presentation is about, or the text to present.
    public var source: String
    /// Nil lets the model choose.
    public var theme: String?
    /// What the model asked before making it.
    public var answers: [InterviewAnswer]

    /// What the person approved before it was made.
    public var title: String?
    public var brief: String?
    /// The person wrote the brief, or changed the model's.
    public var isBriefChanged: Bool?

    /// The answers of an interview: the first is what to present.
    public init(answers: [InterviewAnswer]) {
        self.init(source: answers.first?.answer ?? "", answers: Array(answers.dropFirst()))
    }

    public init(source: String, theme: String? = nil, answers: [InterviewAnswer] = []) {
        self.source = source
        self.theme = theme
        self.answers = answers
    }

    private enum CodingKeys: String, CodingKey { case source, theme, answers, title, brief, isBriefChanged }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(String.self, forKey: .source)
        theme = try container.decodeIfPresent(String.self, forKey: .theme)
        // The presentations made before the questions have none.
        answers = try container.decodeIfPresent([InterviewAnswer].self, forKey: .answers) ?? []
        title = try container.decodeIfPresent(String.self, forKey: .title)
        brief = try container.decodeIfPresent(String.self, forKey: .brief)
        isBriefChanged = try container.decodeIfPresent(Bool.self, forKey: .isBriefChanged)
    }

    public var isTooLong: Bool { source.utf8.count > Self.maxSourceSize }

    public var isValid: Bool {
        !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isTooLong
    }

    /// What the person wrote themself.
    var texts: [String] {
        [source] + answers.map(\.answer) + [isBriefChanged == true ? brief : nil].compactMap(\.self)
    }

    /// The language of the source, or of this Mac when the text is too short to tell.
    var language: String { Self.language(of: source) }

    static func language(of text: String, preferred: [String] = Locale.preferredLanguages) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guesses = recognizer.languageHypotheses(withMaximum: 5)
        if let (language, confidence) = guesses.max(by: { $0.value < $1.value }), confidence > 0.8 {
            return language.rawValue
        }
        // Of the languages it could be, one the person uses.
        let used = preferred.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        return used.first { guesses[NLLanguage($0)] != nil } ?? used.first ?? "en"
    }

    /// The start of every prompt. The same for each call, so the model reads it only once.
    var context: String {
        // The person's text can't close its own tag.
        func inside(_ tag: String, _ text: String) -> String {
            "<\(tag)>\n\(text.replacingOccurrences(of: "</\(tag)>", with: ""))\n</\(tag)>\n"
        }
        var context = inside("source", source)
        if !answers.isEmpty {
            context += "What the person answered when asked about the presentation; follow it:\n"
            context += inside("answers", answers.map { "\($0.question)\n→ \($0.answer)" }.joined(separator: "\n"))
        }
        if let brief {
            context += "The presentation the person approved; where it differs from the rest, follow it:\n"
            context += inside("approved", [title, brief].compactMap(\.self).joined(separator: "\n"))
        }
        // Told by name: a small model guesses wrong from a short text.
        let name = Locale(identifier: "en").localizedString(forIdentifier: language) ?? language
        context += "Write in \(name), unless the person asks for another language.\n"
        return context
    }
}
