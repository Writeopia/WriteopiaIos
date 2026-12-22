import Foundation
import Testing
@testable import EditorFeature
import WrAITestSupport
import WrModels
import WrNetwork
import WrPresentations

private let document = WrDocument(id: "d", title: "Sky", workspaceId: "w", content: [
    StoryStep(id: "t", type: .title, text: "Sky", position: Rank.at(0)),
    StoryStep(id: "a", type: .text, text: "Why is it blue?", position: Rank.at(1)),
])

/// Publishes and generates, like `WebPresentationsAPI` in an online workspace.
final class FakeWebPresentations: @MainActor WebPresentationPublishing, @MainActor WebPresentationGenerating {
    func publish(documentId: String, title: String, html: String, presentationId: String?, folderId: String?) async throws -> WebPresentation {
        WebPresentation(id: presentationId ?? "wp", documentId: documentId, title: title, url: "https://pages.test/wp", updatedAt: 1)
    }

    func presentations(ofDocument documentId: String) async throws -> [WebPresentation] { [] }
    func workspacePresentations() async throws -> [WebPresentation] { [] }
    func update(id: String, folderId: String?, favorite: Bool?) async throws -> WebPresentation { throw APIError.notFound }
    func delete(id: String) async throws {}

    func generatePresentation(documentId: String, onStage: @escaping (String) -> Void) async throws -> WebPresentation {
        WebPresentation(id: "wp2", documentId: documentId, title: "Sky", url: "https://pages.test/wp2", updatedAt: 5)
    }
}

@Suite struct EditorPresentationsTests {
    @Test func theEditorOffersPresentationsInAnOnlineWorkspace() {
        let online = NoteEditorViewModel(
            documentId: "d",
            repository: OneDocumentRepository(document),
            isPremium: true,
            webPresentations: FakeWebPresentations()
        )
        #expect(online.showsPresentations)
        #expect(online.presentations?.documentId == "d")
        #expect(!online.presentationsNeedPremium)

        let free = NoteEditorViewModel(documentId: "d", repository: OneDocumentRepository(document), webPresentations: FakeWebPresentations())
        #expect(free.showsPresentations)
        #expect(free.presentationsNeedPremium)

        // The private space has nowhere to publish: no button, whatever the AI.
        let offline = NoteEditorViewModel(documentId: "d", repository: OneDocumentRepository(document), aiClient: FakeAi())
        #expect(!offline.showsPresentations)
        #expect(!offline.presentationsNeedPremium)
    }
}
