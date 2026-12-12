import Foundation

public extension Notification.Name {
    /// Posted when a document gets a new icon, with the id of the document as the object and the
    /// new `IconInfo` (absent when removed) under "icon", so an open editor shows it by the title.
    static let documentIconChanged = Notification.Name("io.writeopia.documentIconChanged")
}
