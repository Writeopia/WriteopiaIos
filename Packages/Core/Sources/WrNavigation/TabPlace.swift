import SwiftUI

/// Where a tab of the Mac app is: what a new tab opens on (the value of its window) and what it
/// saves to come back to at the next launch. Mirrors `TabPlace` of the Compose desktop app.
public enum TabPlace: Codable, Hashable, Sendable {
    case document(id: String, title: String)
    case folder(id: String)
    case favorites
    case graph
}

public extension EnvironmentValues {
    /// Opens a document or folder in a new tab of the window; nil where there are no tabs (iOS).
    @Entry var openInNewTab: ((TabPlace) -> Void)?
}
