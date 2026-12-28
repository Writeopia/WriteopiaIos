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

/// An image the person added to a slide.
public struct SlideImage: Codable, Equatable, Sendable {
    public enum Place: String, Codable, Sendable, CaseIterable { case side, background }

    /// `assets/<name>`, next to the deck.
    public var src: String
    public var alt: String
    public var place: Place

    public init(src: String, alt: String, place: Place) {
        self.src = src
        self.alt = alt
        self.place = place
    }

    var name: String { String(src.split(separator: "/").last ?? "") }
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
    public var image: SlideImage?

    public init(id: String, layout: String, status: Status, transition: String? = nil, fields: [Field], image: SlideImage? = nil) {
        self.id = id
        self.layout = layout
        self.status = status
        self.transition = transition
        self.fields = fields
        self.image = image
    }

    public var title: String { fields.first { $0.key == SlideCatalog.titleKey }?.text ?? "" }
}
