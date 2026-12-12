import Foundation
import Testing
@testable import PresentationsFeature
import WrModels
import WrNetwork
import WrPresentations
import WrStorage

/// The backend's generate route: has the AI write a page and publishes it.
final class FakeWebGenerator: WebPresentationGenerating {
    var error: Error?
    /// The stages the job goes through before it ends.
    var stages: [String] = []
    /// Called after each stage is reported, to look at the view model meanwhile.
    var afterStage: () -> Void = {}
    private(set) var generatedFor: [String] = []

    func generatePresentation(documentId: String, onStage: @escaping (String) -> Void) async throws -> WebPresentation {
        generatedFor.append(documentId)
        for stage in stages {
            onStage(stage)
            afterStage()
        }
        if let error { throw error }
        return WebPresentation(id: "wp2", documentId: documentId, title: "Sky", url: "https://pages.test/wp2", updatedAt: 5)
    }
}

@Suite struct PresentationsViewModelTests {
    @Test func theCloudPublishesThePresentationOfTheDocument() async {
        let generator = FakeWebGenerator()
        var flushed = false
        let viewModel = PresentationsViewModel(documentId: "d1", generator: generator, beforeGenerate: { flushed = true })

        let page = await viewModel.generate()

        #expect(page?.url == "https://pages.test/wp2")
        #expect(viewModel.created?.id == "wp2")
        #expect(generator.generatedFor == ["d1"])
        #expect(flushed, "the pending edits go to the backend first")
        #expect(!viewModel.isGenerating)
        #expect(viewModel.error == nil)
    }

    @Test func theSheetShowsWhatTheBackendIsDoing() async {
        let generator = FakeWebGenerator()
        generator.stages = ["queued", "planning", "writing", "checking", "fixing", "publishing", "thinking"]
        let viewModel = PresentationsViewModel(documentId: "d1", generator: generator)
        var shown: [String?] = []
        generator.afterStage = { shown.append(viewModel.stage) }

        #expect(viewModel.stage == nil)
        await viewModel.generate()

        #expect(shown == [
            "Starting…", "Planning the presentation…", "Writing the page…", "Checking how it looks…",
            "Fixing what didn't look right…", "Publishing…", "Working…",
        ])
        #expect(viewModel.stage == nil, "no stage once it is made")
    }

    @Test func aFailureShowsTheReason() async {
        let generator = FakeWebGenerator()
        generator.error = WebPresentationError("The document was not found on the server. Sync it and try again.")
        let viewModel = PresentationsViewModel(documentId: "d1", generator: generator)

        #expect(await viewModel.generate() == nil)
        #expect(viewModel.error == "The document was not found on the server. Sync it and try again.")
        #expect(viewModel.created == nil)
        #expect(!viewModel.isGenerating)
    }

    @Test func aNewAttemptClearsTheLastError() async {
        let generator = FakeWebGenerator()
        generator.error = WebPresentationError("The cloud AI is not available right now.")
        let viewModel = PresentationsViewModel(documentId: "d1", generator: generator)
        await viewModel.generate()

        generator.error = nil
        await viewModel.generate()

        #expect(viewModel.error == nil)
        #expect(viewModel.created?.id == "wp2")
    }
}
