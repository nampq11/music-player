import Foundation

/// Mapping between the typed catalog and relational rows. Track ordering and rule evaluation stay in PlayerCore.
enum SQLiteCatalogRows {
    typealias Database = SQLiteConnection
    typealias Value = SQLiteConnection.Value
    typealias Row = SQLiteConnection.Row

    struct Settings {
        let revision: Int64
        let songOrder: SongOrder?
        let activeEvent: UUID?
        let compactedThrough: Int?
    }

    static func settings(_ database: Database) throws -> Settings {
        let rows = try database.query("SELECT revision, song_order, active_event_id, compacted_through FROM settings") {
            row in
            let name = try row.optionalText(1)
            let order = name.flatMap(SongOrder.init(rawValue:))
            guard name == nil || order != nil else { throw CatalogError.invalidIndex }
            return Settings(
                revision: try row.integer(0), songOrder: order,
                activeEvent: try row.optionalUUID(2), compactedThrough: try row.optionalInt(3))
        }
        guard rows.count == 1, let settings = rows.first, settings.revision >= 0 else {
            throw CatalogError.invalidIndex
        }
        return settings
    }

    static func load(_ database: Database, settings: Settings) throws -> LibraryCatalog {
        var snapshot = LibraryCatalog.Snapshot()
        snapshot.tracks = try tracks(database)
        snapshot.folders = try ordered(database, "SELECT position, id, name, parent_id FROM folders ORDER BY position")
        {
            PlaylistFolder(id: try $0.uuid(1), name: try $0.text(2), parentID: try $0.optionalUUID(3))
        }
        snapshot.playlists = try loadPlaylists(database)
        snapshot.favoriteIDs = try readTrackIDs(database, "SELECT track_id FROM favorites")
        snapshot.hiddenTrackIDs = try readTrackIDs(database, "SELECT track_id FROM hidden_tracks")
        snapshot.pins = try ordered(database, "SELECT position, id, target FROM pins ORDER BY position") {
            LibraryPin(id: try $0.uuid(1), target: try $0.decode(LibraryPinTarget.self, 2))
        }
        snapshot.smartPlaylists = try ordered(
            database, "SELECT position, id, name, rule_match, rules FROM smart_playlists ORDER BY position"
        ) { row in
            let name = try row.text(2)
            guard LibraryCatalog.isValidName(name), let match = RuleMatch(rawValue: try row.text(3)) else {
                throw CatalogError.invalidIndex
            }
            return try SmartPlaylist(id: row.uuid(1), name: name, match: match, rules: row.decode([SmartRule].self, 4))
        }
        snapshot.history = try ordered(
            database, "SELECT position, id, track_id, started_at, measured_days FROM history ORDER BY position"
        ) {
            PlayEvent(
                id: try $0.uuid(1), trackID: try $0.uuid(2),
                date: Date(timeIntervalSinceReferenceDate: try $0.real(3)),
                measuredDays: try $0.optionalDecode([Int: Double].self, 4))
        }
        snapshot.listeningArchive = try loadArchive(database, compactedThrough: settings.compactedThrough)
        snapshot.songOrder = settings.songOrder
        snapshot.activeListeningEventID = settings.activeEvent
        return try LibraryCatalog(snapshot: snapshot)
    }

    static func tracks(_ database: Database) throws -> [Track] {
        try ordered(
            database,
            """
            SELECT position, id, file_name, title, artist, album, duration, format, byte_count, sample_rate,
                   codec, channels, bit_depth, estimated_bitrate, content_hash, artwork_available,
                   album_tags, replay_gain, descriptive_tags, added_at, credits, metadata_overrides FROM tracks ORDER BY position
            """, read: readTrack)
    }

    private static func readTrack(_ row: Row) throws -> Track {
        let artwork = try row.optionalInt(15)
        let bitrate = try row.optionalReal(13)
        guard artwork.map({ $0 == 0 || $0 == 1 }) ?? true, bitrate.map({ $0 > 0 }) ?? true else {
            throw CatalogError.invalidIndex
        }
        return Track(
            id: try row.uuid(1), fileName: try row.text(2), title: try row.text(3), artist: try row.text(4),
            album: try row.text(5), duration: try row.real(6), format: try row.text(7), byteCount: try row.integer(8),
            sampleRate: try row.optionalReal(9), codec: try row.optionalText(10), channels: try row.optionalInt(11),
            bitDepth: try row.optionalInt(12), estimatedBitrate: bitrate, contentHash: try row.optionalText(14),
            artworkAvailable: artwork.map { $0 == 1 }, albumTags: try row.optionalDecode(AlbumTags.self, 16),
            replayGain: try row.optionalDecode(ReplayGainTags.self, 17),
            descriptiveTags: try row.optionalDecode(DescriptiveTags.self, 18),
            addedAt: try row.optionalReal(19).map { Date(timeIntervalSinceReferenceDate: $0) },
            credits: try row.optionalDecode(MetadataValues.self, 20),
            metadataOverrides: try row.optionalDecode(MetadataValues.self, 21))
    }

    private static func ordered<T>(
        _ database: Database, _ sql: String, read: (Row) throws -> T
    ) throws -> [T] {
        let rows = try database.query(sql) { (try $0.int(0), try read($0)) }
        guard rows.enumerated().allSatisfy({ $0.offset == $0.element.0 }) else { throw CatalogError.invalidIndex }
        return rows.map { $0.1 }
    }

    private static func loadPlaylists(_ database: Database) throws -> [Playlist] {
        var membership: [UUID: [PlaylistEntry]] = [:]
        let entries = try database.query(
            "SELECT playlist_id, position, id, track_id FROM playlist_entries ORDER BY playlist_id, position"
        ) { (try $0.uuid(0), try $0.int(1), PlaylistEntry(id: try $0.uuid(2), trackID: try $0.uuid(3))) }
        for (playlist, position, entry) in entries {
            guard position == membership[playlist, default: []].count else { throw CatalogError.invalidIndex }
            membership[playlist, default: []].append(entry)
        }
        let lists = try ordered(database, "SELECT position, id, name, folder_id FROM playlists ORDER BY position") {
            row in
            let id = try row.uuid(1)
            return Playlist(
                id: id, name: try row.text(2), entries: membership.removeValue(forKey: id) ?? [],
                folderID: try row.optionalUUID(3))
        }
        guard membership.isEmpty else { throw CatalogError.invalidIndex }
        return lists
    }

    private static func readTrackIDs(_ database: Database, _ sql: String) throws -> Set<UUID> {
        let rows = try database.query(sql) { try $0.uuid(0) }
        let result = Set(rows)
        guard result.count == rows.count else { throw CatalogError.invalidIndex }
        return result
    }

    private static func loadArchive(_ database: Database, compactedThrough: Int?) throws -> ListeningArchive {
        let dayRows = try database.query("SELECT day, track_id, total FROM daily_totals") {
            (try $0.int(0), try $0.uuid(1), try $0.decode(ListeningTotal.self, 2))
        }
        var days: [Int: [UUID: ListeningTotal]] = [:]
        for (day, id, total) in dayRows {
            guard days[day, default: [:]].updateValue(total, forKey: id) == nil else { throw CatalogError.invalidIndex }
        }
        let lifetime = try database.query("SELECT track_id, total FROM lifetime_totals") {
            (try $0.uuid(0), try $0.decode(ListeningTotal.self, 1))
        }
        var totals: [UUID: ListeningTotal] = [:]
        for (id, total) in lifetime {
            guard totals.updateValue(total, forKey: id) == nil else { throw CatalogError.invalidIndex }
        }
        return ListeningArchive(days: days, lifetime: totals, compactedThrough: compactedThrough)
    }

    static func save(
        _ catalog: LibraryCatalog.Snapshot, replacing old: LibraryCatalog.Snapshot,
        revision: Int64, in database: Database
    ) throws {
        try syncOrdered(old.tracks, catalog.tracks, deleting: "DELETE FROM tracks WHERE id = ?", in: database) {
            try writeTrack($1, at: $0, in: database)
        }
        try syncOrdered(old.folders, catalog.folders, deleting: "DELETE FROM folders WHERE id = ?", in: database) {
            try database.execute(
                """
                INSERT INTO folders(id, position, name, parent_id) VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position, name=excluded.name, parent_id=excluded.parent_id
                """, [.uuid($1.id), .integer(Int64($0)), .text($1.name), .uuid($1.parentID)])
        }
        try writePlaylists(catalog.playlists, replacing: old.playlists, in: database)
        try syncSet(
            old.favoriteIDs, catalog.favoriteIDs, deleting: "DELETE FROM favorites WHERE track_id = ?",
            inserting: "INSERT INTO favorites(track_id) VALUES (?)", in: database)
        try syncSet(
            old.hiddenTrackIDs, catalog.hiddenTrackIDs, deleting: "DELETE FROM hidden_tracks WHERE track_id = ?",
            inserting: "INSERT INTO hidden_tracks(track_id) VALUES (?)", in: database)
        try syncOrdered(old.pins, catalog.pins, deleting: "DELETE FROM pins WHERE id = ?", in: database) {
            try database.execute(
                """
                INSERT INTO pins(id, position, target) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position, target=excluded.target
                """, [.uuid($1.id), .integer(Int64($0)), try .encoded($1.target)])
        }
        try syncOrdered(
            old.smartPlaylists, catalog.smartPlaylists, deleting: "DELETE FROM smart_playlists WHERE id = ?",
            in: database
        ) {
            try database.execute(
                """
                INSERT INTO smart_playlists(id, position, name, rule_match, rules) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position, name=excluded.name,
                    rule_match=excluded.rule_match, rules=excluded.rules
                """,
                [.uuid($1.id), .integer(Int64($0)), .text($1.name), .text($1.match.rawValue), try .encoded($1.rules)])
        }
        // The previous and current active events may contain newer time from the independent position sidecar.
        // Flush their values on any structural save, even when the in-memory before/after events compare equal.
        let activeEvents = Set([old.activeListeningEventID, catalog.activeListeningEventID].compactMap { $0 })
        try syncOrdered(
            old.history, catalog.history, deleting: "DELETE FROM history WHERE id = ?",
            forcing: activeEvents, in: database
        ) {
            try database.execute(
                """
                INSERT INTO history(id, position, track_id, started_at, measured_days) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position, track_id=excluded.track_id,
                    started_at=excluded.started_at, measured_days=excluded.measured_days
                """,
                [
                    .uuid($1.id), .integer(Int64($0)), .uuid($1.trackID),
                    .real($1.date.timeIntervalSinceReferenceDate), try .encoded($1.measuredDays),
                ])
        }
        try writeArchive(catalog.listeningArchive, replacing: old.listeningArchive, in: database)
        try database.execute(
            """
            UPDATE settings SET revision=?, song_order=?, active_event_id=?, compacted_through=? WHERE id=1
            """,
            [
                .integer(revision), .string(catalog.songOrder?.rawValue), .uuid(catalog.activeListeningEventID),
                .number(catalog.listeningArchive.compactedThrough),
            ])
    }

    private static func writeTrack(_ track: Track, at position: Int, in database: Database) throws {
        try database.execute(
            """
            INSERT INTO tracks(id, position, file_name, title, artist, album, duration, format, byte_count,
                sample_rate, codec, channels, bit_depth, estimated_bitrate, content_hash,
                artwork_available, album_tags, replay_gain, descriptive_tags, added_at, credits, metadata_overrides)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET position=excluded.position, file_name=excluded.file_name,
                title=excluded.title, artist=excluded.artist, album=excluded.album, duration=excluded.duration,
                format=excluded.format, byte_count=excluded.byte_count, sample_rate=excluded.sample_rate,
                codec=excluded.codec, channels=excluded.channels, bit_depth=excluded.bit_depth,
                estimated_bitrate=excluded.estimated_bitrate, content_hash=excluded.content_hash,
                artwork_available=excluded.artwork_available, album_tags=excluded.album_tags,
                replay_gain=excluded.replay_gain, descriptive_tags=excluded.descriptive_tags, added_at=excluded.added_at,
                credits=excluded.credits, metadata_overrides=excluded.metadata_overrides
            """,
            [
                .uuid(track.id), .integer(Int64(position)), .text(track.fileName), .text(track.importedTitle),
                .text(track.importedArtist),
                .text(track.importedAlbum), .real(track.duration), .text(track.format), .integer(track.byteCount),
                .decimal(track.sampleRate), .string(track.codec), .number(track.channels), .number(track.bitDepth),
                .decimal(track.estimatedBitrate), .string(track.contentHash),
                .number(track.artworkAvailable.map { $0 ? 1 : 0 }), try .encoded(track.albumTags),
                try .encoded(track.replayGain), try .encoded(track.descriptiveTags),
                .decimal(track.addedAt?.timeIntervalSinceReferenceDate), try .encoded(track.credits),
                try .encoded(track.metadataOverrides),
            ])
    }

    private static func writePlaylists(_ lists: [Playlist], replacing old: [Playlist], in database: Database) throws {
        guard lists != old else { return }
        let byID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let current = Set(lists.map(\.id))
        for list in old where !current.contains(list.id) {
            try database.execute("DELETE FROM playlist_entries WHERE playlist_id = ?", [.uuid(list.id)])
        }
        try syncOrdered(old, lists, deleting: "DELETE FROM playlists WHERE id = ?", in: database) { position, list in
            try database.execute(
                """
                INSERT INTO playlists(id, position, name, folder_id) VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET position=excluded.position, name=excluded.name, folder_id=excluded.folder_id
                """, [.uuid(list.id), .integer(Int64(position)), .text(list.name), .uuid(list.folderID)])
            try syncOrdered(
                byID[list.id]?.entries ?? [], list.entries,
                deleting: "DELETE FROM playlist_entries WHERE playlist_id = ? AND id = ?",
                deleteScope: [.uuid(list.id)], in: database
            ) { index, entry in
                try database.execute(
                    """
                    INSERT INTO playlist_entries(playlist_id, id, position, track_id) VALUES (?, ?, ?, ?)
                    ON CONFLICT(playlist_id, id) DO UPDATE SET position=excluded.position, track_id=excluded.track_id
                    """, [.uuid(list.id), .uuid(entry.id), .integer(Int64(index)), .uuid(entry.trackID)])
            }
        }
    }

    private static func writeArchive(
        _ archive: ListeningArchive, replacing old: ListeningArchive, in database: Database
    )
        throws
    {
        guard archive != old else { return }
        for day in Set(old.days.keys).union(archive.days.keys) {
            let before = old.days[day] ?? [:]
            let after = archive.days[day] ?? [:]
            guard before != after else { continue }
            for id in before.keys where after[id] == nil {
                try database.execute(
                    "DELETE FROM daily_totals WHERE day = ? AND track_id = ?", [.integer(Int64(day)), .uuid(id)])
            }
            for (id, total) in after where before[id] != total {
                try database.execute(
                    """
                    INSERT INTO daily_totals(day, track_id, total) VALUES (?, ?, ?)
                    ON CONFLICT(day, track_id) DO UPDATE SET total=excluded.total
                    """, [.integer(Int64(day)), .uuid(id), try .encoded(total)])
            }
        }
        for id in old.lifetime.keys where archive.lifetime[id] == nil {
            try database.execute("DELETE FROM lifetime_totals WHERE track_id = ?", [.uuid(id)])
        }
        for (id, total) in archive.lifetime where old.lifetime[id] != total {
            try database.execute(
                """
                INSERT INTO lifetime_totals(track_id, total) VALUES (?, ?)
                ON CONFLICT(track_id) DO UPDATE SET total=excluded.total
                """, [.uuid(id), try .encoded(total)])
        }
    }

    /// Only changed records (or changed positions) are encoded and written.
    private static func syncOrdered<T: Identifiable & Equatable>(
        _ old: [T], _ current: [T], deleting: String, deleteScope: [Value] = [], forcing: Set<UUID> = [],
        in database: Database,
        write: (Int, T) throws -> Void
    ) throws where T.ID == UUID {
        guard old != current || !forcing.isEmpty else { return }
        // Import and playlist append retain the previous order. No identity map or rewrites are needed in that case.
        if forcing.isEmpty, current.count > old.count, current.prefix(old.count).elementsEqual(old) {
            for position in old.count..<current.count { try write(position, current[position]) }
            return
        }
        let previous = Dictionary(
            uniqueKeysWithValues: old.enumerated().map { ($0.element.id, ($0.offset, $0.element)) })
        let ids = Set(current.map(\.id))
        for item in old where !ids.contains(item.id) { try database.execute(deleting, deleteScope + [.uuid(item.id)]) }
        for (position, item) in current.enumerated() {
            if let before = previous[item.id], before.0 == position, before.1 == item, !forcing.contains(item.id) {
                continue
            }
            try write(position, item)
        }
    }

    private static func syncSet(
        _ old: Set<UUID>, _ current: Set<UUID>, deleting: String, inserting: String, in database: Database
    ) throws {
        for id in old.subtracting(current) { try database.execute(deleting, [.uuid(id)]) }
        for id in current.subtracting(old) { try database.execute(inserting, [.uuid(id)]) }
    }
}
