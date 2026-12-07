import Foundation
import WrModels

/// What the local folder sync needs from the workspace: every folder and document, and a way
/// to put back the ones read from the files.
public protocol WorkspaceFolderStore: AnyObject {
    /// Every folder and document of the workspace; the documents without their steps.
    func allContents() async throws -> FolderContents
    /// The document with its steps.
    func document(id: String) async throws -> WrDocument
    /// Stores a folder read from a file, new or changed. When there's a backend, it goes up
    /// with the next sync.
    func storeFromFile(_ folder: Folder) async throws
    /// Stores a document read from a file, new or changed, steps included. When there's a
    /// backend, it goes up with the next sync.
    func storeFromFile(_ document: WrDocument) async throws
}
