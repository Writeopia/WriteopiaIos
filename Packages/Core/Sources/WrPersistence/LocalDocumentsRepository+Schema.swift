
extension LocalDocumentsRepository {
    // MARK: - Schema

    /// Story step positions became ranks (`Rank`): ten zero-padded digits plus an optional base-36
    /// fraction, kept in a TEXT column; before, the column held numbers: indexes (0, 1, 2...),
    /// fractions (1.5) or whole numbers 10000 apart. Once, the steps of every document are
    /// renumbered in their order to the ranks of 0, 1, 2... (children are nested in the JSON, so
    /// only the top-level rows are here) and the table is rebuilt, since SQLite can't change the
    /// type of a column. The JSON of a row may still carry the old number; the column wins.
    func migratePositionsIfNeeded() throws {
        guard try meta("positions_rank") == nil else { return }

        try db.transaction {
            try db.execute(
                """
                CREATE TABLE story_step_ranks (
                    id TEXT NOT NULL,
                    document_id TEXT NOT NULL,
                    position TEXT NOT NULL,
                    last_updated_at INTEGER,
                    content TEXT NOT NULL,
                    PRIMARY KEY (document_id, id)
                );
                INSERT INTO story_step_ranks (id, document_id, position, last_updated_at, content)
                SELECT s.id, s.document_id,
                    printf('%010d', 1000000 + (SELECT COUNT(*) FROM story_step o
                     WHERE o.document_id = s.document_id
                       AND (o.position < s.position OR (o.position = s.position AND o.id < s.id)))),
                    s.last_updated_at, s.content
                FROM story_step s;
                DROP TABLE story_step;
                ALTER TABLE story_step_ranks RENAME TO story_step;
                CREATE INDEX IF NOT EXISTS story_step_document ON story_step(document_id);
                """
            )
            try setMeta("positions_rank", "1")
        }
    }

    /// The indentation of a step (`StoryStep.depth`) got its own column; databases made before
    /// get it with every step at 0, which is what their JSON says too. The positions migration
    /// above rebuilds the table without it, so this runs after.
    func addStepDepthIfNeeded() throws {
        let columns = try db.query("PRAGMA table_info(story_step)") { $0.text(1) }
        guard !columns.contains("depth") else { return }
        try db.execute("ALTER TABLE story_step ADD COLUMN depth INTEGER NOT NULL DEFAULT 0")
    }

    /// The slides the AI made inside the app are gone (presentations are published web pages,
    /// `web_presentation`): their tables go from the databases made before. Safe to run every time.
    func dropSlidePresentations() throws {
        try db.execute(
            """
            DROP INDEX IF EXISTS presentation_step_presentation;
            DROP INDEX IF EXISTS presentation_document;
            DROP TABLE IF EXISTS presentation_step;
            DROP TABLE IF EXISTS presentation;
            """
        )
    }

    func createSchema() throws {
        try db.execute(
            """
            CREATE TABLE IF NOT EXISTS document (
                id TEXT PRIMARY KEY NOT NULL,
                title TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                last_updated_at INTEGER NOT NULL,
                last_synced_at INTEGER,
                workspace_id TEXT NOT NULL,
                favorite INTEGER NOT NULL DEFAULT 0,
                parent_document_id TEXT NOT NULL,
                icon TEXT,
                icon_tint INTEGER,
                is_locked INTEGER NOT NULL DEFAULT 0,
                published INTEGER NOT NULL DEFAULT 0,
                deleted INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS document_parent ON document(parent_document_id);

            CREATE TABLE IF NOT EXISTS story_step (
                id TEXT NOT NULL,
                document_id TEXT NOT NULL,
                position TEXT NOT NULL,
                last_updated_at INTEGER,
                content TEXT NOT NULL,
                depth INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (document_id, id)
            );
            CREATE INDEX IF NOT EXISTS story_step_document ON story_step(document_id);

            CREATE TABLE IF NOT EXISTS story_step_tombstone (
                step_id TEXT PRIMARY KEY NOT NULL,
                document_id TEXT NOT NULL,
                workspace_id TEXT NOT NULL,
                deleted_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS pending_favorite (
                document_id TEXT PRIMARY KEY NOT NULL,
                workspace_id TEXT NOT NULL,
                favorite INTEGER NOT NULL,
                changed_at INTEGER NOT NULL
            );

            CREATE TABLE IF NOT EXISTS folder (
                id TEXT PRIMARY KEY NOT NULL,
                parent_id TEXT NOT NULL,
                workspace_id TEXT NOT NULL,
                title TEXT NOT NULL,
                created_at INTEGER,
                last_updated_at INTEGER,
                last_synced_at INTEGER,
                favorite INTEGER NOT NULL DEFAULT 0,
                icon TEXT,
                icon_tint INTEGER,
                deleted INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS folder_parent ON folder(parent_id);

            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY NOT NULL, value TEXT);

            CREATE TABLE IF NOT EXISTS document_tag (
                id TEXT PRIMARY KEY NOT NULL,
                workspace_id TEXT NOT NULL,
                name TEXT NOT NULL,
                description TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                last_updated_at INTEGER NOT NULL,
                last_synced_at INTEGER,
                deleted INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS document_tag_workspace ON document_tag(workspace_id);

            CREATE TABLE IF NOT EXISTS document_tag_link (
                document_id TEXT NOT NULL,
                tag_id TEXT NOT NULL,
                PRIMARY KEY (document_id, tag_id)
            );
            CREATE INDEX IF NOT EXISTS document_tag_link_document ON document_tag_link(document_id);

            CREATE TABLE IF NOT EXISTS web_presentation (
                id TEXT PRIMARY KEY NOT NULL,
                workspace_id TEXT NOT NULL,
                document_id TEXT NOT NULL,
                folder_id TEXT NOT NULL,
                title TEXT NOT NULL,
                url TEXT NOT NULL,
                favorite INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                pending_folder INTEGER NOT NULL DEFAULT 0,
                pending_favorite INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS web_presentation_workspace ON web_presentation(workspace_id);
            """
        )
    }
}
