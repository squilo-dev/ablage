import Foundation

/// Schema migrations. Each migration runs once, in order, inside a transaction.
/// Never edit a shipped migration; append a new one instead.
enum Schema {
    struct Migration {
        let version: Int
        let sql: String
    }

    static let migrations: [Migration] = [
        Migration(version: 1, sql: v1),
        Migration(version: 2, sql: v2),
    ]

    static var currentVersion: Int { migrations.last?.version ?? 0 }

    static func migrate(_ db: Database) throws {
        try db.execute("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                applied_at REAL NOT NULL
            )
            """)
        let applied = Set(try db.query("SELECT version FROM schema_migrations") { $0.int(0) })
        for migration in migrations where !applied.contains(migration.version) {
            try db.transaction {
                try db.execute(migration.sql)
                try db.run(
                    "INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)",
                    [.int(migration.version), .date(Date())]
                )
            }
        }
        enableIncrementalVacuum(db)
    }

    /// Files created before version 2 have no auto-vacuum, so they never shrink after deletions.
    /// Converts them once (VACUUM rewrites the file: about 0.4 s for 60 MB). New files get it at creation
    /// (`Database.init`). A failure (another process holds the file) is retried at the next start.
    static func enableIncrementalVacuum(_ db: Database) {
        guard db.url != nil, (try? db.scalarInt("PRAGMA auto_vacuum")) == 0 else { return }
        do {
            try db.execute("PRAGMA auto_vacuum = INCREMENTAL")
            try db.execute("VACUUM")
        } catch {
            // Stays without auto-vacuum until the next start.
        }
    }

    /// Columns of `items` that feed the FTS index (same names in `items` and `items_fts`).
    static let ftsColumns = ["title", "text", "link_title", "url", "file_names", "app_name", "ocr_text"]

    /// Index-only reads for the panel and the blob GC, and an index for rows awaiting deletion:
    /// - `items_history` also covers `seq` and `id`, so `itemIDs(in: .history)` (each panel open) reads only the
    ///   index instead of every row of the large `items` table.
    /// - Partial indexes on the blob ref columns make `referencedBlobRefs()` index-only as well.
    /// - `items_orphans`: rows in neither list (deleted, kept for undo until the sweep removes them).
    private static let v2 = """
        DROP INDEX items_history;
        CREATE INDEX items_history ON items (in_history, last_copied_at, seq, id);
        CREATE INDEX items_thumbnail_ref ON items (thumbnail_ref) WHERE thumbnail_ref IS NOT NULL;
        CREATE INDEX items_link_icon_ref ON items (link_icon_ref) WHERE link_icon_ref IS NOT NULL;
        CREATE INDEX items_link_image_ref ON items (link_image_ref) WHERE link_image_ref IS NOT NULL;
        CREATE INDEX items_orphans ON items (seq) WHERE in_history = 0 AND pinboard_id IS NULL;
        """

    private static let v1 = """
        CREATE TABLE pinboards (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            color TEXT NOT NULL,
            sort_order INTEGER NOT NULL,
            created_at REAL NOT NULL,
            import_source_id TEXT UNIQUE
        );

        CREATE TABLE apps (
            bundle_id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            icon_png BLOB,
            header_color TEXT,
            updated_at REAL NOT NULL
        );

        CREATE TABLE items (
            seq INTEGER PRIMARY KEY,
            id TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            title TEXT,
            text TEXT NOT NULL DEFAULT '',
            is_rich_text INTEGER NOT NULL DEFAULT 0,
            url TEXT,
            link_title TEXT,
            link_icon_ref TEXT,
            link_image_ref TEXT,
            link_fetched_at REAL,
            color TEXT,
            file_urls TEXT,
            file_names TEXT,
            image_width INTEGER,
            image_height INTEGER,
            thumbnail_ref TEXT,
            char_count INTEGER NOT NULL DEFAULT 0,
            byte_size INTEGER NOT NULL DEFAULT 0,
            checksum TEXT NOT NULL,
            app_bundle_id TEXT,
            app_name TEXT,
            created_at REAL NOT NULL,
            last_copied_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            ocr_text TEXT,
            in_history INTEGER NOT NULL DEFAULT 1,
            pinboard_id TEXT REFERENCES pinboards(id) ON DELETE SET NULL,
            pinboard_order INTEGER,
            import_source_id TEXT UNIQUE
        );

        CREATE INDEX items_history ON items (in_history, last_copied_at);
        CREATE INDEX items_pinboard ON items (pinboard_id, pinboard_order);
        CREATE INDEX items_checksum ON items (checksum);
        CREATE INDEX items_recent ON items (last_copied_at);
        CREATE INDEX items_kind ON items (kind, last_copied_at);
        CREATE INDEX items_app ON items (app_bundle_id);

        CREATE TABLE representations (
            item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
            item_index INTEGER NOT NULL,
            position INTEGER NOT NULL,
            type TEXT NOT NULL,
            size INTEGER NOT NULL,
            data BLOB,
            blob_ref TEXT,
            PRIMARY KEY (item_id, item_index, position)
        ) WITHOUT ROWID;

        CREATE INDEX representations_blob ON representations (blob_ref) WHERE blob_ref IS NOT NULL;

        CREATE VIRTUAL TABLE items_fts USING fts5(
            title, text, link_title, url, file_names, app_name, ocr_text,
            content = 'items',
            content_rowid = 'seq',
            tokenize = 'unicode61 remove_diacritics 2'
        );

        CREATE TRIGGER items_fts_insert AFTER INSERT ON items BEGIN
            INSERT INTO items_fts (rowid, title, text, link_title, url, file_names, app_name, ocr_text)
            VALUES (new.seq, new.title, new.text, new.link_title, new.url, new.file_names, new.app_name, new.ocr_text);
        END;

        CREATE TRIGGER items_fts_delete AFTER DELETE ON items BEGIN
            INSERT INTO items_fts (items_fts, rowid, title, text, link_title, url, file_names, app_name, ocr_text)
            VALUES ('delete', old.seq, old.title, old.text, old.link_title, old.url, old.file_names, old.app_name, old.ocr_text);
        END;

        CREATE TRIGGER items_fts_update
        AFTER UPDATE OF title, text, link_title, url, file_names, app_name, ocr_text ON items BEGIN
            INSERT INTO items_fts (items_fts, rowid, title, text, link_title, url, file_names, app_name, ocr_text)
            VALUES ('delete', old.seq, old.title, old.text, old.link_title, old.url, old.file_names, old.app_name, old.ocr_text);
            INSERT INTO items_fts (rowid, title, text, link_title, url, file_names, app_name, ocr_text)
            VALUES (new.seq, new.title, new.text, new.link_title, new.url, new.file_names, new.app_name, new.ocr_text);
        END;
        """
}
