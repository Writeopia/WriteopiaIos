import Foundation
import WrForceGraph
import WrModels

/// What the hubs of the documents graph are: the folders of the workspace, or its tags.
public enum GraphGrouping: String, CaseIterable, Identifiable, Sendable {
    case folders
    case tags

    public var id: String { rawValue }
}

/// Builds the nodes and links of the graph, like `GraphRepository` and `toGraph` of the Kotlin
/// app: the root is never a node, an item under several hubs is one node with one link per hub.
public enum DocumentsGraphBuilder {
    public static func byFolders(_ contents: FolderContents) -> (nodes: [GraphNodeData], links: [GraphLinkData]) {
        var nodes: [GraphNodeData] = []
        var seen: Set<String> = []
        for folder in contents.folders where seen.insert(folder.id).inserted {
            nodes.append(GraphNodeData(id: folder.id, label: folder.title, kind: .folder))
        }
        for document in contents.documents where seen.insert(document.id).inserted {
            nodes.append(GraphNodeData(id: document.id, label: document.title, kind: .document))
        }

        var links: [GraphLinkData] = []
        for folder in contents.folders where seen.contains(folder.parentId) {
            links.append(GraphLinkData(source: folder.parentId, target: folder.id))
        }
        for document in contents.documents {
            if let parent = document.parentId, seen.contains(parent) {
                links.append(GraphLinkData(source: parent, target: document.id))
            }
        }
        return (nodes, links)
    }

    /// Every live tag is a hub, each document hangs from each of its tags, folders don't appear.
    public static func byTags(documents: [WrDocument], tags: [DocumentTag]) -> (nodes: [GraphNodeData], links: [GraphLinkData]) {
        let live = tags.filter { !$0.deleted }
        var nodes = live.map { GraphNodeData(id: $0.id, label: $0.name, kind: .tag) }
        var seen = Set(live.map(\.id))
        for document in documents where seen.insert(document.id).inserted {
            nodes.append(GraphNodeData(id: document.id, label: document.title, kind: .document))
        }

        var links: [GraphLinkData] = []
        for document in documents {
            for tagId in document.tagIds where seen.contains(tagId) {
                links.append(GraphLinkData(source: tagId, target: document.id))
            }
        }
        return (nodes, links)
    }
}
