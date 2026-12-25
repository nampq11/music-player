import Foundation
import Testing

@testable import PlayerCore

@Test func sqliteRoundTripKeepsOrderedRelationshipsAndBoundedListeningState() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let a = catalogTrack("First", hash: String(repeating: "a", count: 64))
    let b = catalogTrack("Second", hash: String(repeating: "b", count: 64))
    var catalog = try storage.load()
    try catalog.insert(a)
    try catalog.insert(b)
    try catalog.toggleFavorite(a.id)
    try catalog.setHidden(true, trackID: b.id)
    let folder = try catalog.createFolder(named: "Folder")
    let child = try catalog.createFolder(named: "Child", in: folder)
    let playlist = try catalog.createPlaylist(
        named: "Road", in: child, adding: [a.id, b.id, a.id], duplicates: .addAnyway)
    try catalog.setPinned(true, target: .playlist(playlist))
    let smart = try SmartPlaylist(name: "Local", match: .any, rules: [.favorite(true)])
    try catalog.saveSmartPlaylist(smart)
    try catalog.setPinned(true, target: .smart(.saved(smart.id)))
    catalog.songOrder = .artist
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    for _ in 0...LibraryCatalog.historyLimit { catalog.recordPlay(a.id, on: date) }
    let event = try #require(catalog.activeListeningEventID)
    let accepted = catalog.applyListeningProgress(
        .init(eventID: event, days: [Int(date.timeIntervalSince1970 / 86_400): 14]))
    #expect(accepted)
    try storage.save(catalog)
    #expect(try LibraryStorage(at: root).load() == catalog)
    #expect(try storage.index.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("library.json").path))
    let before = catalog
    try catalog.remove(a.id)
    try storage.save(catalog, replacing: before)
    #expect(try storage.load() == catalog)
    #expect(catalog.playlists[0].trackIDs == [b.id])
}

@Test func sqliteTransactionRollsBackRowsWhenTheFinalWriteFailsAndRecovers() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LibraryStorage(at: root)
    let a = catalogTrack("Existing")
    let b = catalogTrack("Candidate")
    var baseline = try store.load()
    try baseline.insert(a)
    let playlist = try baseline.createPlaylist(named: "Saved", adding: [a.id, a.id], duplicates: .addAnyway)
    try store.save(baseline)
    let connection = try SQLiteConnection(at: store.index)
    try connection.execute(
        """
        CREATE TRIGGER simulated_failure BEFORE UPDATE ON settings
        BEGIN SELECT RAISE(ABORT, 'fixture'); END
        """)
    var updated = baseline
    try updated.insert(b)
    try updated.addTrack(b.id, to: playlist)
    try updated.toggleFavorite(b.id)
    #expect(throws: CatalogError.invalidIndex) { try store.save(updated, replacing: baseline) }
    #expect(try LibraryStorage(at: root).load() == baseline)
    try connection.execute("DROP TRIGGER simulated_failure")
    try store.save(updated, replacing: baseline)
    #expect(try LibraryStorage(at: root).load() == updated)
}

@Test func sqliteRejectsConcurrentStaleWritersAndBusyConnections() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let one = try LibraryStorage(at: root)
    var before = try one.load()
    let track = catalogTrack()
    try before.insert(track)
    try one.save(before)
    let two = try LibraryStorage(at: root)
    let stale = try two.load()
    var updated = before
    try updated.toggleFavorite(track.id)
    try one.save(updated, replacing: before)
    #expect(throws: CatalogError.staleStorage) { try two.save(stale, replacing: stale) }
    #expect(try two.load() == updated)
    let connection = try SQLiteConnection(at: one.index)
    try connection.execute("BEGIN IMMEDIATE")
    #expect(throws: CatalogError.storageBusy) { try one.save(before, replacing: updated) }
    try connection.execute("ROLLBACK")
    #expect(try one.load() == updated)
}

@Test func sqliteFullDatabaseRollsBackAnEarlierRowInTheTransaction() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let database = try SQLiteConnection(at: storage.index)
    let pages = try #require(try database.query("PRAGMA page_count") { try $0.int(0) }.first)
    _ = try database.query("PRAGMA max_page_count = \(pages)") { try $0.int(0) }
    #expect(throws: CatalogError.storageUnavailable) {
        try database.transaction {
            try database.execute("UPDATE settings SET song_order = 'Artist' WHERE id = 1")
            try database.execute(
                "INSERT INTO tracks(id, position, file_name, title, artist, album, duration, format, byte_count) VALUES (?,0,?,?, 'A','B',1,'WAV',4)",
                [.text(UUID().uuidString), .text("Fixture.wav"), .text(String(repeating: "a", count: 2_000_000))])
        }
    }
    #expect(try storage.load() == LibraryCatalog())
}

@Test func sqliteLegacyStorageAndUnexpectedVersionAreNeverSilentlyReplaced() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let legacy = root.appendingPathComponent("library.json")
    let json = Data("old test library".utf8)
    try json.write(to: legacy)
    #expect(throws: CatalogError.previousLibrary) { _ = try LibraryStorage(at: root) }
    #expect(try Data(contentsOf: legacy) == json)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("library.sqlite3").path))
    let fresh = try LibraryStorage(at: root.appendingPathComponent("Fresh"))
    let db = try SQLiteConnection(at: fresh.index)
    try db.execute("PRAGMA user_version = 99")
    let before = try Data(contentsOf: fresh.index)
    #expect(throws: CatalogError.unknownVersion) { try fresh.load() }
    #expect(throws: CatalogError.unknownVersion) { try fresh.save(LibraryCatalog()) }
    #expect(try Data(contentsOf: fresh.index) == before)
}

@Test func sqliteRejectsUnexpectedJournalLinksAndPreservesExternalBytes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LibraryStorage(at: root)
    let original = root.appendingPathComponent("Original.txt")
    let bytes = Data([1, 2, 3])
    try bytes.write(to: original)
    let link = root.appendingPathComponent("library.sqlite3-journal")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
    #expect(throws: CatalogError.invalidIndex) { try store.load() }
    #expect(throws: CatalogError.invalidIndex) { try store.save(LibraryCatalog()) }
    #expect(try Data(contentsOf: original) == bytes)
}

@Test func sqliteStructuralCommitFlushesProgressBeforeTheActiveEventChanges() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let song = catalogTrack()
    var playing = try storage.load()
    let empty = playing
    try playing.insert(song)
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let event = UUID()
    playing.recordPlay(song.id, on: date, eventID: event)
    try storage.save(playing, replacing: empty)
    let day = Int(date.timeIntervalSince1970 / 86_400)
    let progress = ListeningProgress(eventID: event, days: [day: 54])
    try storage.saveListeningProgress(progress)
    let accepted = playing.applyListeningProgress(progress)
    #expect(accepted)
    var next = playing
    next.recordPlay(song.id, on: date.addingTimeInterval(60))
    try storage.save(next, replacing: playing)
    let reloaded = try LibraryStorage(at: root).load()
    #expect(reloaded == next)
    #expect(reloaded.history.last?.measuredDays == [day: 54])
}

@Test func sqliteFreshInitializationLeavesAnInterruptedStageOrUnindexedMediaUntouched() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let stage = root.appendingPathComponent(".catalog-fixture")
    try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    let previousStage = stage.appendingPathComponent("library.sqlite3")
    let sentinel = Data("interrupted staging".utf8)
    try sentinel.write(to: previousStage)
    let fresh = try LibraryStorage(at: root)
    #expect(try fresh.load() == LibraryCatalog())
    #expect(try Data(contentsOf: previousStage) == sentinel)

    let oldRoot = root.appendingPathComponent("Old")
    let music = oldRoot.appendingPathComponent("Music")
    try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
    let audio = music.appendingPathComponent(UUID().uuidString + ".wav")
    let bytes = Data([4, 3, 2, 1])
    try bytes.write(to: audio)
    #expect(throws: CatalogError.previousLibrary) { _ = try LibraryStorage(at: oldRoot) }
    #expect(try Data(contentsOf: audio) == bytes)
    #expect(!FileManager.default.fileExists(atPath: oldRoot.appendingPathComponent("library.sqlite3").path))
}

@Test func sqliteFreshInitializationDoesNotReuseAnUnownedRollbackJournal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let journal = root.appendingPathComponent("library.sqlite3-journal")
    let bytes = Data([5, 4, 3, 2, 1])
    try bytes.write(to: journal)
    #expect(throws: CatalogError.invalidIndex) { _ = try LibraryStorage(at: root) }
    #expect(try Data(contentsOf: journal) == bytes)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("library.sqlite3").path))
}

@Test func sqliteRejectsAnAncestorLinkRatherThanOpeningThroughIt() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let destination = root.appendingPathComponent("Owned", isDirectory: true)
    let alias = root.appendingPathComponent("Alias", isDirectory: true)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: destination)
    let name = "fixture.sqlite3"
    #expect(throws: CatalogError.storageUnavailable) {
        _ = try SQLiteConnection(at: alias.appendingPathComponent(name), mode: .creating)
    }
    #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent(name).path))
    _ = try SQLiteConnection(at: destination.appendingPathComponent(name), mode: .creating)
    #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent(name).path))
}

@Test func sqliteV1UpgradePreservesOwnedIdentityAndOriginalTags() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let track = catalogTrack("Original", hash: String(repeating: "c", count: 64))
    var catalog = try storage.load()
    try catalog.insert(track)
    try catalog.toggleFavorite(track.id)
    try storage.save(catalog)
    do {
        let db = try SQLiteConnection(at: storage.index)
        try db.transaction {
            try db.execute("ALTER TABLE tracks DROP COLUMN credits")
            try db.execute("ALTER TABLE tracks DROP COLUMN metadata_overrides")
            try db.execute("PRAGMA user_version = 1")
        }
    }
    let upgraded = try LibraryStorage(at: root)
    #expect(try upgraded.load() == catalog)
    let db = try SQLiteConnection(at: upgraded.index)
    #expect(try db.query("PRAGMA user_version") { try $0.int(0) } == [2])
    var edited = catalog
    try edited.setMetadataOverrides(MetadataValues([.title: "Edited", .genre: "Jazz"]), for: track.id)
    edited.applyCredits([track.id: try MetadataValues([.composer: "Original composer"])])
    try upgraded.save(edited, replacing: catalog)
    let roundTrip = try LibraryStorage(at: root).load()
    #expect(roundTrip == edited)
    let restored = try #require(roundTrip.tracks.first)
    #expect(restored.title == "Edited" && restored.importedTitle == "Original")
    #expect(restored.contentHash == track.contentHash && restored.fileName == track.fileName)
    #expect(restored.metadataValue(for: .composer) == "Original composer")
}

@Test func failedSchemaUpgradeRollsBackAddedColumnsAndVersion() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let db = try SQLiteConnection(at: storage.index)
    try db.transaction {
        try db.execute("ALTER TABLE tracks DROP COLUMN credits")
        try db.execute("PRAGMA user_version = 1")
    }
    // The second ALTER fails because the corrupt v1 fixture already contains metadata_overrides.
    #expect(throws: CatalogError.invalidIndex) { try storage.load() }
    #expect(try db.query("PRAGMA user_version") { try $0.int(0) } == [1])
    let columns = try db.query("PRAGMA table_info(tracks)") { try $0.text(1) }
    #expect(!columns.contains("credits"))
    #expect(columns.contains("metadata_overrides"))
}

@Test func canonicalSystemBasePreservesLiteralNoFollowPathAndRejectsLibraryLinks() throws {
    let canonicalTemp = try LibraryStorage.canonicalSystemDirectory(FileManager.default.temporaryDirectory)
    let fixture = canonicalTemp.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: fixture) }
    let real = fixture.appendingPathComponent("System", isDirectory: true)
    let alias = fixture.appendingPathComponent("SystemAlias", isDirectory: true)
    try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
    let resolved = try LibraryStorage.canonicalSystemDirectory(alias)
    #expect(resolved.path == real.path)
    let root = resolved.appendingPathComponent("Library", isDirectory: true)
    let storage = try LibraryStorage(at: root)
    #expect(try storage.load() == LibraryCatalog())
    let link = resolved.appendingPathComponent("NotOwned", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    #expect(throws: (any Error).self) { _ = try LibraryStorage(at: link) }
    #expect(try storage.load() == LibraryCatalog())
}
