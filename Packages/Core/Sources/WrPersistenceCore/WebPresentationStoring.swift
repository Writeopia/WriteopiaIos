import Foundation
import WrModels

/// Where the local copies of the published presentations are kept (the app database).
public protocol WebPresentationStoring: AnyObject {
    func storedWebPresentations(workspaceId: String) throws -> [StoredWebPresentation]
    func storeWebPresentations(_ presentations: [StoredWebPresentation]) throws
    func deleteWebPresentations(ids: [String]) throws
}
