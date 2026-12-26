import Foundation

/// A presentation as the slide framework reads it (`deck.json`, format 1 of WriteopiaSlides).
public struct Deck: Codable, Equatable, Sendable {
    public struct Theme: Codable, Equatable, Sendable {
        public var id: String
        public var accent: String?

        public init(id: String, accent: String? = nil) {
            self.id = id
            self.accent = accent
        }
    }

    public var format = 1
    public let id: String
    public var title: String
    public var language: String
    public var theme: Theme
    public var slides: [Slide]

    public init(id: String, title: String, language: String, theme: Theme, slides: [Slide]) {
        self.id = id
        self.title = title
        self.language = language
        self.theme = theme
        self.slides = slides
    }

    public var isFinished: Bool { slides.allSatisfy { $0.status == .ready } }
}

public struct Slide: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, ready, failed }

    public struct Field: Codable, Equatable, Sendable {
        public let key: String
        public var text: String

        public init(_ key: String, _ text: String) {
            self.key = key
            self.text = text
        }
    }

    public let id: String
    public var layout: String
    public var status: Status
    public var transition: String?
    public var fields: [Field]

    public init(id: String, layout: String, status: Status, transition: String? = nil, fields: [Field]) {
        self.id = id
        self.layout = layout
        self.status = status
        self.transition = transition
        self.fields = fields
    }

    public var title: String { fields.first { $0.key == SlideCatalog.titleKey }?.text ?? "" }
}
