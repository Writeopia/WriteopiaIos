import Foundation

/// Who may open an item (a presentation, later a document): `ItemAccessResponse` in Kotlin.
public struct ItemAccess: Decodable, Equatable, Sendable {
    /// A person outside the workspace the item is shared with, who can only view it.
    public struct Person: Decodable, Equatable, Identifiable, Sendable {
        public var id: String
        public var email: String

        public init(id: String, email: String) {
            self.id = id
            self.email = email
        }
    }

    /// "public" (anyone with the link) or "workspace".
    public var visibility: String
    /// What "Copy link" copies: opens the item for whoever may open it.
    public var link: String
    public var people: [Person]

    public var isPublic: Bool { visibility == "public" }

    public init(visibility: String, link: String, people: [Person]) {
        self.visibility = visibility
        self.link = link
        self.people = people
    }
}
