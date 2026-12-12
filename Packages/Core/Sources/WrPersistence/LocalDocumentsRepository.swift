import Foundation
import WrModels
import WrPersistenceCore
import WrTutorials

/// Documents and folders in a SQLite database, with a schema that mirrors the Compose app
/// (`documentEntity`, `storyStepEntity`, `folderEntity`). It's the whole storage of the private
/// space, and the local cache of each workspace of the open space.
///
/// Steps are rows of their own so an edit writes only what changed; the content of a step is
/// kept as JSON, which carries nested steps, tags, spans and links as they are.
public final class LocalDocumentsRepository: DocumentsRepository, StepStore, WebPresentationStoring {
    private let directory: URL
    /// The workspace the documents belong to.
    public let workspaceId: String
    private let seedsWelcome: Bool
    let db: SQLiteDatabase
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    public convenience init(
        directory: URL = LocalDocumentsRepository.defaultDirectory,
        workspaceId: String = Workspace.localId,
        seedsWelcome: Bool = true,
        composeDatabase: URL? = nil
    ) {
        do {
            try self.init(
                opening: directory,
                workspaceId: workspaceId,
                seedsWelcome: seedsWelcome,
                importsLegacyJson: true,
                journalMode: .wal,
                composeDatabase: composeDatabase
            )
        } catch {
            fatalError("Could not open the documents database: \(error)")
        }
    }

    /// The private space in a folder the user picked (the Mac app). The folder is left as it
    /// is: JSON files already there are not imported nor moved, and the database uses a single
    /// file so folders synced by iCloud Drive or Dropbox stay consistent. Throws when the folder
    /// can't be written, so a stale choice can fall back to the default location.
    public static func inUserFolder(_ directory: URL, composeDatabase: URL? = nil) throws -> LocalDocumentsRepository {
        try LocalDocumentsRepository(
            opening: directory,
            workspaceId: Workspace.localId,
            seedsWelcome: true,
            importsLegacyJson: false,
            journalMode: .delete,
            composeDatabase: composeDatabase
        )
    }

    /// The database of the Compose desktop app, whose offline space the private space of the
    /// Mac app takes over. Nil on iOS.
    public static var composeDatabaseLocation: URL? {
        #if os(macOS)
        ComposeDatabase.defaultLocation
        #else
        nil
        #endif
    }

    init(
        opening directory: URL,
        workspaceId: String,
        seedsWelcome: Bool,
        importsLegacyJson: Bool,
        journalMode: SQLiteDatabase.JournalMode,
        composeDatabase: URL? = nil
    ) throws {
        self.directory = directory
        self.workspaceId = workspaceId
        self.seedsWelcome = seedsWelcome
        db = try SQLiteDatabase(url: directory.appending(path: "writeopia.sqlite"), journalMode: journalMode)
        try createSchema()
        try dropSlidePresentations()
        try migratePositionsIfNeeded()
        try addStepDepthIfNeeded()
        if importsLegacyJson {
            try importJsonFilesIfNeeded()
        }
        if let composeDatabase {
            // An unreadable database is tried again on the next launch; the app opens anyway.
            try? importComposeDatabaseIfNeeded(from: composeDatabase)
        }
    }

    /// Where the documents are kept.
    public var location: URL { directory }

    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Writeopia/PrivateSpace", directoryHint: .isDirectory)
    }

    /// Local cache of a workspace of the open space.
    public static func cache(forWorkspace workspaceId: String) -> LocalDocumentsRepository {
        LocalDocumentsRepository(
            directory: URL.applicationSupportDirectory.appending(path: "Writeopia/Workspaces/\(workspaceId)", directoryHint: .isDirectory),
            workspaceId: workspaceId,
            seedsWelcome: false
        )
    }

    // MARK: - Meta

    func meta(_ key: String) throws -> String? {
        try db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) }.first
    }

    func setMeta(_ key: String, _ value: String) throws {
        try db.run("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [.text(key), .text(value)])
    }

    /// Earlier versions kept each document and folder in a JSON file. They're imported once and
    /// moved to `imported-json`, so nothing is lost.
    private func importJsonFilesIfNeeded() throws {
        guard try meta("json_imported") == nil else { return }
        defer { try? setMeta("json_imported", "1") }

        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let jsonFiles = files.filter { $0.lastPathComponent.hasSuffix(".wrdoc.json") || $0.lastPathComponent.hasSuffix(".wrfolder.json") }
        guard !jsonFiles.isEmpty else { return }

        for url in jsonFiles {
            guard let data = try? Data(contentsOf: url) else { continue }
            if url.lastPathComponent.hasSuffix(".wrdoc.json"), let document = try? decoder.decode(WrDocument.self, from: data) {
                try store(document)
            } else if let folder = try? decoder.decode(Folder.self, from: data) {
                try store(folder)
            }
        }
        // A private space that had files was already seeded.
        try setMeta("seeded", "1")

        let archive = directory.appending(path: "imported-json", directoryHint: .isDirectory)
        try? fileManager.createDirectory(at: archive, withIntermediateDirectories: true)
        for url in jsonFiles {
            try? fileManager.moveItem(at: url, to: archive.appending(path: url.lastPathComponent))
        }
    }

    /// Brings over, once, the offline space of the Compose desktop app. Its database is left as
    /// it is. A document or folder that is already here and was changed later is kept.
    func importComposeDatabaseIfNeeded(from url: URL) throws {
        guard try meta("compose_db_imported") == nil else { return }
        guard let compose = try ComposeDatabase(url: url) else {
            try setMeta("compose_db_imported", "1")
            return
        }
        let contents = try compose.contents(workspaceId: workspaceId)

        try db.transaction {
            for folder in contents.folders {
                if let stored = try storedFolder(id: folder.id),
                   (stored.lastUpdatedAt ?? .distantPast) >= (folder.lastUpdatedAt ?? .distantPast) {
                    continue
                }
                try store(folder)
            }
            for tag in contents.tags where try storedTag(id: tag.id) == nil {
                try storeTag(tag)
            }
            for document in contents.documents {
                if let stored = try storedDocument(id: document.id), stored.lastUpdatedAt >= document.lastUpdatedAt {
                    continue
                }
                try writeMetadata(document)
                try db.run("DELETE FROM story_step WHERE document_id = ?", [.text(document.id)])
                for step in document.content {
                    try writeStep(step, documentId: document.id)
                }
            }
            // The Compose app already gave this space its tutorials.
            if !contents.isEmpty {
                try setMeta("seeded", "1")
            }
            try setMeta("compose_db_imported", "1")
        }
    }

    /// Gives a brand new private space the tutorial notes of the Compose app, so both apps
    /// start the same way; a single welcome note when they can't be read.
    func seedIfNeeded() throws {
        guard seedsWelcome, try meta("seeded") == nil else { return }
        try setMeta("seeded", "1")
        guard try db.query("SELECT COUNT(*) FROM document", row: { $0.integer(0) }).first == 0 else { return }

        let tutorials = Tutorials.documents(workspaceId: workspaceId)
        guard tutorials.isEmpty else {
            for document in tutorials {
                try store(document)
            }
            return
        }

        let welcome = WrDocument(
            id: UUID().uuidString,
            title: String(localized: "Welcome to Writeopia"),
            workspaceId: workspaceId,
            content: [
                StoryStep(type: .title, text: String(localized: "Welcome to Writeopia"), position: Rank.first),
                StoryStep(
                    type: .message,
                    text: String(localized: "This is your private space. Everything you write here stays on this device."),
                    position: Rank.at(1)
                ),
                StoryStep(type: .message, text: String(localized: "Getting started"), tags: [TagInfo(tag: "H2")], position: Rank.at(2)),
                StoryStep(type: .checkItem, text: String(localized: "Create a folder to organise your notes"), checked: false, position: Rank.at(3)),
                StoryStep(type: .checkItem, text: String(localized: "Create your first document"), checked: false, position: Rank.at(4)),
                StoryStep(
                    type: .unorderedListItem,
                    text: String(localized: "Sign in from Settings > Account to sync your notes"),
                    position: Rank.at(5)
                ),
            ],
            parentId: Folder.rootId
        )
        try store(welcome)
    }
}
