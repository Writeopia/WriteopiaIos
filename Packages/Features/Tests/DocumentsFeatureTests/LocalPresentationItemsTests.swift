import Foundation
import Testing
@testable import DocumentsFeature
import WrAI
import WrLocalPresentations
import WrModels

/// The presentations made on this Mac, among the documents of a folder.
@Suite final class LocalPresentationItemsTests {
    /// Not reachable: the presentations stay without slides, which is enough for a list.
    private final class NoModel: StructuredGenerating {
        func generate(_ request: StructuredRequest) async throws -> Data { throw URLError(.cannotConnectToHost) }
        func prewarm() async {}
    }

    private let folder = URL.temporaryDirectory.appending(path: "local-items-\(UUID().uuidString)")
    private let library: LocalPresentations
    private let repository = FakeDocumentsRepository()

    init() {
        library = LocalPresentations(folder: folder, aiTasks: AiTasks())
        repository.foldersById["talks"] = Folder(id: "talks", parentId: "root", title: "Talks", workspaceId: "w")
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private func make(_ title: String, in folderId: String = "root") throws -> String {
        try library.create(PresentationRequest(source: title), folderId: folderId, ai: NoModel()) { _ in }
    }

    private func screen(_ folderId: String = "root") async -> FolderContentsViewModel {
        let viewModel = FolderContentsViewModel(folderId: folderId, repository: repository, localPresentations: library)
        await viewModel.load()
        return viewModel
    }

    @Test func showInTheirFolder() async throws {
        let top = try make("Top"), talk = try make("Talk", in: "talks"), lost = try make("Lost", in: "deleted")
        let root = await screen(), talks = await screen("talks")
        #expect(Set(root.items.map(\.id)) == [top, lost], "one whose folder was deleted comes to the top level")
        #expect(talks.items.map(\.id) == [talk])
        #expect(root.items.allSatisfy { $0.isPresentation && !$0.isFolder && $0.route == nil })
        #expect(!root.isEmpty)
    }

    @Test func aNewOneShowsWithoutLoadingAgain() async throws {
        let root = await screen()
        #expect(root.isEmpty)
        let id = try make("Now")
        #expect(root.items.map(\.id) == [id])
    }

    @Test func areFavoritedMovedAndDeletedTogether() async throws {
        let first = try make("First"), second = try make("Second")
        let root = await screen()
        root.select(first, true)
        #expect(root.selectionHasFolders, "neither copied nor summarized")
        await root.favoriteSelected()
        #expect(await screen(FolderContentsViewModel.favoritesId).items.map(\.id) == [first])

        root.select(first, true)
        root.select(second, true)
        await root.moveSelected(to: "talks")
        #expect(root.isEmpty)
        #expect(repository.moves.isEmpty, "they aren't documents")

        let talks = await screen("talks")
        talks.select(second, true)
        await talks.deleteSelected()
        #expect(library.presentations.map(\.id) == [first])
        #expect(LocalPresentations(folder: folder, aiTasks: AiTasks()).presentations.map(\.folderId) == ["talks"], "saved")
    }

    @Test func aDropIntoAFolderCanBeUndone() async throws {
        let id = try make("Drag me")
        let root = await screen()
        let item = try #require(root.items.first)
        let talks = try #require(repository.foldersById["talks"])
        #expect(await root.move(item.payload.rawValue, into: talks))
        #expect(root.isEmpty && library[id]?.folderId == "talks")
        let drop = try #require(root.lastDrop)
        #expect(drop.itemTitle == "Drag me")
        await root.undo(drop)
        #expect(root.items.map(\.id) == [id])
    }
}
