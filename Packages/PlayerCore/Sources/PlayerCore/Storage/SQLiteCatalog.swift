import Foundation

/// Serializes transactions for this storage instance; the database revision detects a different writer.
final class SQLiteCatalog: @unchecked Sendable {
    private let root: URL
    let index: URL
    private let lock = NSLock()
    private var revision: Int64?
    private static let applicationID: Int64 = 0x4652_4D54  // FRMT
    private static let schemaVersion: Int64 = 2

    init(root: URL) throws {
        self.root = root
        index = root.appendingPathComponent("library.sqlite3")
        try LibraryStorage.requireDirectory(root)
        if try !LibraryStorage.regularFilePresent(index) {
            // Pre-release JSON libraries are never migrated or silently replaced.
            let legacy = root.appendingPathComponent("library.json")
            if try LibraryStorage.regularFilePresent(legacy) { throw CatalogError.previousLibrary }
            for suffix in ["-journal", "-wal", "-shm"] {
                if try LibraryStorage.regularFilePresent(root.appendingPathComponent(index.lastPathComponent + suffix))
                {
                    throw CatalogError.invalidIndex
                }
            }
            for name in ["Music", "Artwork", "Lyrics"] {
                let directory = root.appendingPathComponent(name, isDirectory: true)
                do {
                    try LibraryStorage.requireDirectory(directory)
                    if try !FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty {
                        throw CatalogError.previousLibrary
                    }
                } catch let error where error.isMissingFile { continue }
            }
            for name in ["playback.json", "playback-position.json", "listening-progress.json"] {
                if try LibraryStorage.regularFilePresent(root.appendingPathComponent(name)) {
                    throw CatalogError.previousLibrary
                }
            }
            try initialize()
        }
    }

    func load() throws -> LibraryCatalog {
        try lock.withLock {
            let database = try open()
            let (catalog, loadedRevision) = try database.transaction(writing: false) {
                try verifyIntegrity(database)
                let settings = try SQLiteCatalogRows.settings(database)
                return (try SQLiteCatalogRows.load(database, settings: settings), settings.revision)
            }
            revision = loadedRevision
            return catalog
        }
    }

    /// A read-only snapshot validates the current on-disk catalog without changing the owner's revision
    /// or running a migration. Busy or damaged databases are reported, never silently repaired by the audit.
    func auditCatalog() throws -> LibraryCatalog {
        let database = try open(readOnly: true)
        return try database.transaction(writing: false) {
            try verifyIntegrity(database)
            return try SQLiteCatalogRows.load(database, settings: SQLiteCatalogRows.settings(database))
        }
    }

    func auditTracks() throws -> [Track] {
        let database = try open(readOnly: true)
        return try database.transaction(writing: false) { try SQLiteCatalogRows.tracks(database) }
    }

    /// The in-memory catalog owner supplies its previous snapshot to avoid reloading unrelated rows.
    func save(_ catalog: LibraryCatalog, replacing previous: LibraryCatalog?) throws {
        try lock.withLock {
            let database = try open()
            let committed = try database.transaction {
                let settings = try SQLiteCatalogRows.settings(database)
                if let revision, revision != settings.revision { throw CatalogError.staleStorage }
                guard settings.revision < Int64.max else { throw CatalogError.invalidIndex }
                let baseline: LibraryCatalog
                if let previous, revision != nil {
                    baseline = previous
                } else {
                    baseline = try SQLiteCatalogRows.load(database, settings: settings)
                }
                let next = settings.revision + 1
                try SQLiteCatalogRows.save(catalog.snapshot, replacing: baseline.snapshot, revision: next, in: database)
                return next
            }
            revision = committed
        }
    }

    private func initialize() throws {
        let files = FileManager.default
        let stage = root.appendingPathComponent(".catalog-" + UUID().uuidString, isDirectory: true)
        #if os(iOS)
            // Journal files created in the same protected directory must remain available after the first unlock.
            try files.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: root.path)
        #endif
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let stagedIndex = stage.appendingPathComponent(index.lastPathComponent)
        do {
            let database = try SQLiteConnection(at: stagedIndex, mode: .creating)
            guard try database.query("PRAGMA journal_mode = DELETE", read: { try $0.text(0) }) == ["delete"] else {
                throw CatalogError.invalidIndex
            }
            try database.transaction {
                for statement in SQLiteCatalogSchema.tables { try database.execute(statement) }
                try database.execute("PRAGMA application_id = \(Self.applicationID)")
                try database.execute("PRAGMA user_version = \(Self.schemaVersion)")
                try database.execute("INSERT INTO settings(id, revision) VALUES (1, 0)")
            }
            try verifyIntegrity(database)
        }  // Close the staging database before publishing its single, complete file.
        for suffix in ["-journal", "-wal", "-shm"] {
            if try LibraryStorage.regularFilePresent(stage.appendingPathComponent(index.lastPathComponent + suffix)) {
                throw CatalogError.invalidIndex
            }
        }
        #if os(iOS)
            try files.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: stagedIndex.path)
        #endif
        try files.moveItem(at: stagedIndex, to: index)
    }

    private func open(readOnly: Bool = false) throws -> SQLiteConnection {
        try LibraryStorage.requireDirectory(root)
        guard try LibraryStorage.regularFilePresent(index) else { throw CatalogError.invalidIndex }
        // A rollback journal is expected after an interrupted transaction; SQLite recovers it on open.
        _ = try LibraryStorage.regularFilePresent(root.appendingPathComponent(index.lastPathComponent + "-journal"))
        for suffix in ["-wal", "-shm"] {
            if try LibraryStorage.regularFilePresent(root.appendingPathComponent(index.lastPathComponent + suffix)) {
                throw CatalogError.invalidIndex
            }
        }
        let database = try SQLiteConnection(at: index, mode: readOnly ? .readOnly : .existing)
        guard try database.query("PRAGMA application_id", read: { try $0.integer(0) }) == [Self.applicationID],
            try database.query("PRAGMA journal_mode", read: { try $0.text(0) }) == ["delete"]
        else { throw CatalogError.invalidIndex }
        let version = try database.query("PRAGMA user_version", read: { try $0.integer(0) })
        if version == [1], !readOnly {
            try database.transaction {
                // Recheck after acquiring the write lock, in case another opener already upgraded.
                let current = try database.query("PRAGMA user_version", read: { try $0.integer(0) })
                if current == [Self.schemaVersion] { return }
                guard current == [1] else { throw CatalogError.unknownVersion }
                try verifyIntegrity(database)
                try database.execute("ALTER TABLE tracks ADD COLUMN credits BLOB")
                try database.execute("ALTER TABLE tracks ADD COLUMN metadata_overrides BLOB")
                try database.execute("PRAGMA user_version = \(Self.schemaVersion)")
                // Validate the upgraded typed records before committing the schema change.
                _ = try SQLiteCatalogRows.load(database, settings: SQLiteCatalogRows.settings(database))
            }
        } else if version != [Self.schemaVersion] {
            throw CatalogError.unknownVersion
        }
        return database
    }

    private func verifyIntegrity(_ database: SQLiteConnection) throws {
        guard try database.query("PRAGMA quick_check(1)", read: { try $0.text(0) }) == ["ok"],
            try database.query("SELECT 1 FROM pragma_foreign_key_check LIMIT 1", read: { _ in true }).isEmpty
        else { throw CatalogError.invalidIndex }
    }
}

enum SQLiteCatalogSchema {
    // Position is explicitly stored for every ordered relationship. A single transaction may swap positions;
    // contiguous order is verified when loading, and all foreign references are checked at commit.
    static let tables = [
        """
        CREATE TABLE tracks (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0),
            file_name TEXT NOT NULL COLLATE NOCASE UNIQUE, title TEXT NOT NULL, artist TEXT NOT NULL,
            album TEXT NOT NULL, duration REAL NOT NULL CHECK(duration > 0), format TEXT NOT NULL,
            byte_count INTEGER NOT NULL CHECK(byte_count >= 0), sample_rate REAL, codec TEXT,
            channels INTEGER, bit_depth INTEGER, estimated_bitrate REAL, content_hash TEXT,
            artwork_available INTEGER CHECK(artwork_available IN (0, 1)),
            album_tags BLOB, replay_gain BLOB, descriptive_tags BLOB, added_at REAL, credits BLOB, metadata_overrides BLOB
        )
        """,
        "CREATE INDEX tracks_position ON tracks(position)",
        """
        CREATE TABLE folders (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0), name TEXT NOT NULL,
            parent_id TEXT REFERENCES folders(id) DEFERRABLE INITIALLY DEFERRED
        )
        """,
        """
        CREATE TABLE playlists (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0), name TEXT NOT NULL,
            folder_id TEXT REFERENCES folders(id) DEFERRABLE INITIALLY DEFERRED
        )
        """,
        """
        CREATE TABLE playlist_entries (
            playlist_id TEXT NOT NULL REFERENCES playlists(id) DEFERRABLE INITIALLY DEFERRED,
            id TEXT NOT NULL, position INTEGER NOT NULL CHECK(position >= 0),
            track_id TEXT NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED,
            PRIMARY KEY (playlist_id, id)
        )
        """,
        "CREATE INDEX playlist_entries_track ON playlist_entries(track_id)",
        "CREATE INDEX playlist_entry_order ON playlist_entries(playlist_id, position)",
        "CREATE TABLE favorites (track_id TEXT PRIMARY KEY NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED)",
        "CREATE TABLE hidden_tracks (track_id TEXT PRIMARY KEY NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED)",
        """
        CREATE TABLE pins (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0), target BLOB NOT NULL
        )
        """,
        """
        CREATE TABLE smart_playlists (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0),
            name TEXT NOT NULL, rule_match TEXT NOT NULL, rules BLOB NOT NULL
        )
        """,
        """
        CREATE TABLE history (
            id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL CHECK(position >= 0),
            track_id TEXT NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED,
            started_at REAL NOT NULL, measured_days BLOB
        )
        """,
        "CREATE INDEX history_track ON history(track_id)",
        """
        CREATE TABLE daily_totals (
            day INTEGER NOT NULL, track_id TEXT NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED,
            total BLOB NOT NULL, PRIMARY KEY (day, track_id)
        )
        """,
        "CREATE INDEX daily_totals_track ON daily_totals(track_id)",
        """
        CREATE TABLE lifetime_totals (
            track_id TEXT PRIMARY KEY NOT NULL REFERENCES tracks(id) DEFERRABLE INITIALLY DEFERRED,
            total BLOB NOT NULL
        )
        """,
        """
        CREATE TABLE settings (
            id INTEGER PRIMARY KEY CHECK(id = 1), revision INTEGER NOT NULL CHECK(revision >= 0),
            song_order TEXT, active_event_id TEXT REFERENCES history(id) DEFERRABLE INITIALLY DEFERRED,
            compacted_through INTEGER
        )
        """,
    ]
}
