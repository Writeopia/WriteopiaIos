import Testing
import WrModels
import WrUtils

@Suite struct MarkdownToDocumentTests {
    @Test func readsTheAiSummaryFormat() throws {
        let markdown = """
        # Weekly summary

        ## Decisions
        - Ship the iOS app
        [] Review the sync
        - [x] Write tests
        Plain **bold** paragraph
        """

        let document = try #require(MarkdownToDocument.read(markdown, parentId: "folder", workspaceId: "w"))

        #expect(document.title == "Weekly summary")
        #expect(document.parentId == "folder")
        #expect(document.content.map(\.type.number) == [11, 0, 16, 10, 10, 0])
        #expect(document.content[1].headingLevel == 2)
        #expect(document.content[3].text == "Review the sync")
        #expect(document.content[4].checked == true)
        #expect(document.content[5].text == "Plain bold paragraph")
    }

    @Test func withoutTitleUsesTheFallback() throws {
        let document = try #require(MarkdownToDocument.read("Just text", parentId: "root", workspaceId: "w"))
        #expect(document.title == "Summary")
        #expect(MarkdownToDocument.read("   \n", parentId: "root", workspaceId: "w") == nil)
    }
}
