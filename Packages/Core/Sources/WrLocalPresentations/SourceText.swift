import Foundation

/// What the person wrote, to tell what the model took from it from what it made up.
struct SourceText {
    private let numbers: Set<String>
    private let words: String
    private let hasQuote: Bool

    /// `slidesAsked` is a number about the presentation, not a figure to present.
    init(_ texts: [String], slidesAsked: Int? = nil) {
        let text = texts.joined(separator: "\n")
        var numbers = Self.numbers(in: text)
        if let slidesAsked, let index = numbers.firstIndex(of: String(slidesAsked)) { numbers.remove(at: index) }
        self.numbers = Set(numbers)
        words = Self.plain(text)
        // At least three words between quotation marks: fewer is a name or a term.
        hasQuote = text.contains(/["“”„«»「][^"“”„«»「」\n]*\s[^"“”„«»「」\n]*\s[^"“”„«»「」\n]*["“”»«」]/)
            || text.contains(/「[^「」\n]{8,}」/)
    }

    func offers(_ kind: SlideCatalog.SourceKind) -> Bool {
        switch kind {
        case .number: !numbers.isEmpty
        case .words: hasQuote
        }
    }

    func has(_ text: String, _ kind: SlideCatalog.SourceKind) -> Bool {
        switch kind {
        case .number:
            let used = Self.numbers(in: text)
            return !used.isEmpty && used.allSatisfy(numbers.contains)
        case .words:
            let text = Self.plain(text)
            return text.contains { !$0.isWhitespace } && words.contains(text)
        }
    }

    private static func numbers(in text: String) -> [String] {
        text.matches(of: /\d+(?:[.,]\d+)*/).map { String($0.output) }
    }

    /// Letters and digits only, so other quotation marks or spaces don't matter.
    private static func plain(_ text: String) -> String {
        " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }
}
