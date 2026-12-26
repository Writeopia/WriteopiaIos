import Foundation

/// What the person asked for.
public struct PresentationRequest: Codable, Equatable, Sendable {
    public static let slideCounts = 4...15
    /// In UTF-8 bytes, which follow the tokens better than characters do across languages. More
    /// than this may not fit the model's context.
    public static let maxSourceSize = 16_000

    /// What the presentation is about, or the text to present.
    public var source: String
    public var slideCount: Int
    /// Nil lets the model choose.
    public var theme: String?

    public init(source: String, slideCount: Int, theme: String? = nil) {
        self.source = source
        self.slideCount = slideCount
        self.theme = theme
    }

    public var isTooLong: Bool { source.utf8.count > Self.maxSourceSize }

    public var isValid: Bool {
        !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isTooLong
            && Self.slideCounts.contains(slideCount)
    }
}
