import Foundation
import Testing
import DocumentsGraphFeature
import WrForceGraph
import WrModels

@Suite struct GraphBuilderTests {
    private let folder = Folder(id: "f", parentId: "root", title: "F", workspaceId: "w")
    private let sub = Folder(id: "g", parentId: "f", title: "G", workspaceId: "w")
    private let a = WrDocument(id: "a", title: "A", workspaceId: "w", parentId: "f", tagIds: ["work", "ideas"])
    private let b = WrDocument(id: "b", title: "B", workspaceId: "w", parentId: "root", tagIds: ["work"])
    private let c = WrDocument(id: "c", title: "C", workspaceId: "w", parentId: "root")

    @Test func byFoldersLinksChildrenToTheirFolderAndNeverToTheRoot() {
        let graph = DocumentsGraphBuilder.byFolders(FolderContents(folders: [folder, sub], documents: [a, b, c]))

        #expect(graph.nodes.map(\.id) == ["f", "g", "a", "b", "c"])
        #expect(graph.nodes.filter(\.isHub).map(\.id) == ["f", "g"])
        #expect(Set(graph.links) == [GraphLinkData(source: "f", target: "g"), GraphLinkData(source: "f", target: "a")])
    }

    @Test func byTagsMakesOneNodePerDocumentWithOneLinkPerTag() {
        let tags = [
            DocumentTag(id: "work", workspaceId: "w", name: "Work"),
            DocumentTag(id: "ideas", workspaceId: "w", name: "Ideas"),
            DocumentTag(id: "gone", workspaceId: "w", name: "Gone", deleted: true),
        ]
        let graph = DocumentsGraphBuilder.byTags(documents: [a, b, c], tags: tags)

        #expect(graph.nodes.map(\.id) == ["work", "ideas", "a", "b", "c"])
        #expect(graph.nodes.first { $0.id == "work" }?.kind == .tag)
        #expect(Set(graph.links) == [
            GraphLinkData(source: "work", target: "a"), GraphLinkData(source: "ideas", target: "a"),
            GraphLinkData(source: "work", target: "b"),
        ])
    }
}
