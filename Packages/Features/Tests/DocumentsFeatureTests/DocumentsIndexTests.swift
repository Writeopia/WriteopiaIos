import Foundation
import Testing
import WrAI
import WrModels
@testable import DocumentsFeature

/// An AI that answers each request with the next of `answers`, or fails with `error`.
final class FakeIndexAi: AiStreaming {
    var answers: [String] = []
    var error: Error?
    /// The requests that fail before the answers are given, e.g. a prompt too long.
    var failures = 0
    private(set) var prompts: [(AiCommand, String)] = []

    func stream(_ command: AiCommand, prompt: String) -> AsyncThrowingStream<String, Error> {
        prompts.append((command, prompt))
        let failing = failures > 0
        if failing { failures -= 1 }
        let answer = answers.isEmpty || failing ? nil : answers.removeFirst()
        let error = failing ? AiStreamError(message: "too long") : error
        return AsyncThrowingStream { continuation in
            if let answer { continuation.yield(answer) }
            continuation.finish(throwing: error)
        }
    }
}

@Suite struct DocumentsIndexTests {
    let folder = Folder(id: "folder", parentId: Folder.rootId, title: "Recipes", workspaceId: "w")

    private func document(_ id: String, _ title: String, _ text: String = "", parentId: String = "folder") -> WrDocument {
        WrDocument(id: id, title: title, workspaceId: "w", content: [
            StoryStep(type: .title, text: title, position: Rank.at(0)),
            StoryStep(type: .text, text: text, position: Rank.at(1)),
        ], parentId: parentId)
    }

    private func repository(_ documents: [WrDocument]) -> FakeDocumentsRepository {
        let repository = FakeDocumentsRepository()
        repository.contents = FolderContents(documents: documents)
        repository.documentsById = Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0) })
        return repository
    }

    private func entries(_ titles: String...) -> [IndexEntry] {
        titles.enumerated().map { IndexEntry(id: "id\($0.offset)", title: $0.element, excerpt: "") }
    }

    @Test func theAiGroupsTheDocumentsAndEveryDocumentGetsOneCard() async throws {
        let repository = repository([document("a", "Pasta"), document("b", "Cake"), document("c", "Soup")])
        let ai = FakeIndexAi()
        ai.answers = ["""
            ```json
            {"title": "Recipes index", "intro": "Dishes.",
             "sections": [
               {"heading": "Mains", "documents": [
                 {"number": 1, "description": "Fresh pasta with tomato."},
                 {"number": "3", "description": "A winter soup."}]},
               {"heading": "Desserts", "documents": [2]}]}
            ```
            """]

        let index = try await DocumentsIndexer(repository: repository, aiClient: ai).indexFolder("folder", folderTitle: "Recipes")

        #expect(repository.saved == [index])
        #expect(index.parentId == "folder")
        #expect(index.title == "Recipes index")
        #expect(ai.prompts.first?.0 == .prompt)

        let steps = index.content.sorted { $0.position < $1.position }
        #expect(steps[0].type == .title)
        #expect(steps[1].text == "Dishes.")
        #expect(steps[2].text == "Mains")
        #expect(steps[2].tags.contains { $0.tag == "H2" })
        // Each card is followed by what the AI wrote about it, as a paragraph.
        #expect(steps[3].documentLink?.id == "a")
        #expect(steps[4].type == .text)
        #expect(steps[4].text == "Fresh pasta with tomato.")
        #expect(steps[5].documentLink?.id == "c")
        #expect(steps[6].text == "A winter soup.")
        #expect(steps[7].text == "Desserts")
        // A document given by its number alone has its card and no paragraph.
        #expect(steps[8].documentLink?.id == "b")
        #expect(steps[8].text == "Cake")
        #expect(steps.count == 9)
        #expect(steps.filter { $0.documentLink != nil }.allSatisfy { $0.type == .documentCard })
    }

    @Test func withoutAnAiTheIndexListsEveryDocumentByTitle() async throws {
        let repository = repository([document("b", "beta"), document("a", "Alpha")])

        let index = try await DocumentsIndexer(repository: repository, aiClient: nil).indexDocuments(["b", "a"], into: "target")

        #expect(index.title == "Index")
        #expect(index.parentId == "target")
        #expect(index.content.dropFirst().map(\.documentLink?.id) == ["a", "b"])
    }

    @Test func anUnreadableAnswerStillWritesThePlainIndex() async throws {
        let repository = repository([document("a", "A")])
        let ai = FakeIndexAi()
        ai.answers = ["Sure! Here it is."]

        _ = try await DocumentsIndexer(repository: repository, aiClient: ai).indexDocuments(["a"], into: "target")

        #expect(repository.saved.count == 1)
        #expect(ai.prompts.count == 1)
    }

    @Test func aPromptTooLongIsTriedAgainWithShorterExcerpts() async throws {
        let long = String(repeating: "word ", count: 400)
        let ids = (0..<10).map { "d\($0)" }
        let repository = repository(ids.map { document($0, $0, long) })
        let ai = FakeIndexAi()
        ai.failures = 1
        ai.answers = [#"{"sections": [{"heading": "All", "documents": [2, 1]}]}"#]

        let index = try await DocumentsIndexer(repository: repository, aiClient: ai).indexDocuments(ids, into: "target")

        #expect(ai.prompts.count == 2)
        #expect(ai.prompts[1].1.count < ai.prompts[0].1.count)
        #expect(ai.prompts[1].1.count < IndexEntry.compactPromptBudget + 2_500)
        // The forgotten documents come last, in their order.
        #expect(index.content.compactMap(\.documentLink?.id) == ["d1", "d0"] + ids.dropFirst(2))
    }

    @Test func anEmptyFolderWritesNothing() async {
        let repository = repository([])

        await #expect(throws: DocumentsIndexer.IndexError.noDocuments) {
            try await DocumentsIndexer(repository: repository, aiClient: nil).indexFolder("folder", folderTitle: "Recipes")
        }
        #expect(repository.saved.isEmpty)
    }

    @Test func theFolderIndexLeavesOutTheDocumentsOfOtherFolders() async throws {
        let repository = repository([document("a", "A"), document("x", "Elsewhere", parentId: "other")])

        let index = try await DocumentsIndexer(repository: repository, aiClient: nil).indexFolder("folder", folderTitle: "Recipes")

        #expect(index.title == "Index: Recipes")
        #expect(index.content.compactMap(\.documentLink?.id) == ["a"])
    }

    @Test func parseDropsUnknownAndRepeatedNumbersAndKeepsForgottenDocuments() throws {
        let plan = try #require(IndexPlan.parse(
            #"{"sections": [{"heading": "One", "documents": [1, 1, 9]}, {"heading": "Empty", "documents": []}]}"#,
            count: 3
        ))

        #expect(plan.sections == [
            IndexPlan.Section(heading: "One", documents: [0]),
            IndexPlan.Section(heading: "Other documents", documents: [1, 2]),
        ])
        #expect(plan.title == nil)
    }

    @Test func parseRefusesAnAnswerWithoutSections() {
        #expect(IndexPlan.parse(#"{"title": "x", "sections": []}"#, count: 2) == nil)
        #expect(IndexPlan.parse("no json here", count: 2) == nil)
    }

    @Test func thePromptNumbersTheDocumentsFromOne() {
        let prompt = IndexPrompt.build(entries("First", "Second"), folderTitle: "Work")

        #expect(prompt.contains("1. First"))
        #expect(prompt.contains("2. Second"))
        #expect(prompt.contains("\"Work\""))
    }

    @Test func theSelectionIsIndexedInTheFolderShown() async throws {
        let repository = repository([document("a", "A", parentId: Folder.rootId), document("b", "B", parentId: Folder.rootId)])
        repository.contents.folders = [folder]
        let tasks = AiTasks()
        let viewModel = FolderContentsViewModel(folderId: Folder.rootId, repository: repository, aiTasks: tasks)
        await viewModel.load()

        viewModel.toggleSelection("a")
        viewModel.toggleSelection("folder")
        viewModel.indexSelected()
        #expect(!viewModel.hasSelection)
        #expect(tasks.isActive(prefix: FolderContentsViewModel.indexTaskPrefix))
        await tasks.waitUntilDone(prefix: FolderContentsViewModel.indexTaskPrefix)

        let index = try #require(repository.saved.first)
        #expect(index.parentId == Folder.rootId)
        #expect(index.content.compactMap(\.documentLink?.id) == ["a"])
        #expect(tasks.tasks.first?.status == .completed)
    }
}
