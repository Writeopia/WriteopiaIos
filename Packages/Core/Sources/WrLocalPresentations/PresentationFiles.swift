import Foundation

/// A presentation kept on this Mac: what was asked, and its deck once there is an outline.
public struct LocalPresentation: Equatable, Sendable, Identifiable {
    struct Info: Codable, Equatable, Sendable {
        var request: PresentationRequest
        var createdAt: Date
        // Optional: the first presentations were saved without these.
        var updatedAt: Date?
        var folderId: String?
        var favorite: Bool?
    }

    public let id: String
    var info: Info
    public internal(set) var deck: Deck?

    public var createdAt: Date { info.createdAt }
    public var updatedAt: Date { info.updatedAt ?? info.createdAt }
    public var folderId: String { info.folderId ?? LocalPresentations.rootFolder }
    public var isFavorite: Bool { info.favorite ?? false }
    public var title: String { deck?.title ?? info.request.title ?? String(info.request.source.prefix(60)) }
    public var isFinished: Bool { deck?.isFinished ?? false }
}

/// The presentations of one workspace, each in its folder: `info.json` and `deck.json`.
struct PresentationFiles {
    let folder: URL

    func all() -> [LocalPresentation] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { read($0.lastPathComponent) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func read(_ id: String) -> LocalPresentation? {
        let folder = folder.appending(path: id)
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: folder.appending(path: "info.json")),
              let info = try? decoder.decode(LocalPresentation.Info.self, from: data) else { return nil }
        let deck = (try? Data(contentsOf: folder.appending(path: "deck.json"))).flatMap { try? decoder.decode(Deck.self, from: $0) }
        return LocalPresentation(id: id, info: info, deck: deck)
    }

    /// Each file is replaced whole, so quitting the app never leaves half of one.
    func save(_ presentation: LocalPresentation) throws {
        let folder = folder.appending(path: presentation.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(presentation.info).write(to: folder.appending(path: "info.json"), options: .atomic)
        if let deck = presentation.deck {
            try JSONEncoder().encode(deck).write(to: folder.appending(path: "deck.json"), options: .atomic)
        }
    }

    func asset(_ name: String, of id: String) -> URL {
        folder.appending(path: id).appending(path: "assets").appending(path: name)
    }

    func saveAsset(_ data: Data, name: String, of id: String) throws {
        let file = asset(name, of: id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// Deletes the images that were removed from the slides.
    func deleteUnusedAssets(of presentation: LocalPresentation) {
        // Without a deck that can be read, nothing says which are unused.
        guard let deck = presentation.deck else { return }
        let used = Set(deck.slides.compactMap(\.image?.name))
        let assets = folder.appending(path: presentation.id).appending(path: "assets")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: assets.appending(path: name))
        }
    }

    func delete(_ id: String) throws {
        try FileManager.default.removeItem(at: folder.appending(path: id))
    }
}
