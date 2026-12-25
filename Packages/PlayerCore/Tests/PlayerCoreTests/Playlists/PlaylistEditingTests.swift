import Foundation
import Testing

@testable import PlayerCore

@Test func playlistNamesMembershipAndOrderAreStable() throws {
    var catalog = LibraryCatalog()
    #expect(throws: CatalogError.invalidName) { try catalog.createPlaylist(named: " \n") }
    try catalog.createPlaylist(named: "  Road  ")
    #expect(throws: CatalogError.duplicateName) { try catalog.createPlaylist(named: "ROAD") }
    let id = try #require(catalog.playlists.first?.id)
    try catalog.renamePlaylist(id, to: "Drive")
    let songs = [catalogTrack("First"), catalogTrack("Second"), catalogTrack("Third"), catalogTrack("Fourth")]
    for song in songs {
        try catalog.insert(song)
        try catalog.addTrack(song.id, to: id)
    }
    try catalog.addTrack(songs[0].id, to: id)
    try catalog.moveTracks(in: id, fromOffsets: IndexSet([0, 2]), toOffset: 4)
    #expect(catalog.playlists.first?.trackIDs == [songs[1].id, songs[3].id, songs[0].id, songs[2].id])
    try catalog.moveTracks(in: id, fromOffsets: IndexSet(integer: 100), toOffset: 0)
    #expect(catalog.playlists.first?.trackIDs.count == 4)
    try catalog.removeTrack(songs[2].id, from: id)
    try catalog.deletePlaylist(id)
    #expect(catalog.playlists.isEmpty)
    #expect(catalog.tracks == songs)
}

@Test func batchPlaylistAdditionUsesSourceOrderAndIsAtomicForStaleSelections() throws {
    var catalog = LibraryCatalog()
    let a = catalogTrack("A")
    let b = catalogTrack("B")
    let c = catalogTrack("C")
    for song in [a, b, c] { try catalog.insert(song) }
    try catalog.createPlaylist(named: "Manual", adding: [b.id, b.id])
    let id = try #require(catalog.playlists.first?.id)
    try catalog.addTracks([c.id, b.id, a.id, c.id], to: id)
    #expect(catalog.playlists[0].trackIDs == [b.id, c.id, a.id])
    try catalog.createPlaylist(named: "Empty")
    let empty = try #require(catalog.playlists.last?.id)
    let before = catalog
    #expect(throws: CatalogError.notFound) { try catalog.addTracks([b.id, UUID()], to: empty) }
    #expect(throws: CatalogError.notFound) { try catalog.addTracks([b.id], to: UUID()) }
    #expect(throws: CatalogError.notFound) { try catalog.createPlaylist(named: "Not created", adding: [b.id, UUID()]) }
    #expect(throws: CatalogError.duplicateName) { try catalog.createPlaylist(named: "MANUAL", adding: [a.id]) }
    #expect(catalog == before)
}

@Test func legacyFixtureRemainsDecodableButIsNotMigratedByStorage() throws {
    let a = catalogTrack("A")
    let b = catalogTrack("B")
    var source = LibraryCatalog()
    for track in [a, b] { try source.insert(track) }
    try source.toggleFavorite(a.id)
    let folder = try source.createFolder(named: "Folder")
    let playlist = try source.createPlaylist(named: "Existing", in: folder)
    try source.setPinned(true, target: .playlist(playlist))
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any])
    json["version"] = 1
    let record: [String: Any] = [
        "id": playlist.uuidString, "name": "Existing", "folderID": folder.uuidString,
        "trackIDs": [b.id.uuidString, a.id.uuidString],
    ]
    json["playlists"] = [record]
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let legacy = try JSONSerialization.data(withJSONObject: json)
    let oldIndex = directory.appendingPathComponent("library.json")
    try legacy.write(to: oldIndex)
    #expect(throws: CatalogError.previousLibrary) { _ = try LibraryStorage(at: directory) }
    #expect(try Data(contentsOf: oldIndex) == legacy)
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("library.sqlite3").path))
    // Preserve decoder/backup fixture invariants without changing real on-disk legacy data.
    var migrated = try JSONDecoder().decode(LibraryCatalog.self, from: legacy)
    let storage = try LibraryStorage(at: directory.appendingPathComponent("Fresh"))
    #expect(migrated.tracks == source.tracks && migrated.folders == source.folders && migrated.pins == source.pins)
    #expect(migrated.favoriteIDs == [a.id] && migrated.playlists[0].id == playlist)
    let first = migrated.playlists[0].entries
    #expect(first.map(\.id) == [b.id, a.id] && first.map(\.trackID) == [b.id, a.id])
    try migrated.addTracks([b.id], to: playlist, duplicates: .addAnyway)
    let repeated = migrated.playlists[0].entries
    #expect(repeated.prefix(2).elementsEqual(first) && Set(repeated.map(\.id)).count == 3)
    try storage.save(migrated)
    #expect(try storage.load() == migrated)
    #expect(try Data(contentsOf: oldIndex) == legacy)

    for (version, fields): (Int, [String: Any]) in [
        (1, record.merging(["trackIDs": [b.id.uuidString, b.id.uuidString]]) { _, new in new }),
        (1, record.merging(["entries": []]) { _, new in new }),
        (2, record.merging(["entries": []]) { _, new in new }),
    ] {
        json["version"] = version
        json["playlists"] = [fields]
        let invalid = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: CatalogError.invalidIndex) { try JSONDecoder().decode(LibraryCatalog.self, from: invalid) }
        #expect(try Data(contentsOf: oldIndex) == legacy)
    }
}

@Test func bulkEditsPreserveOrderSkipPolicyAndIndependentQueueAndUndoAtomically() throws {
    let a = catalogTrack("A")
    let b = catalogTrack("B")
    let c = catalogTrack("C")
    var library = LibraryCatalog()
    for song in [a, b, c] { try library.insert(song) }
    let source = try library.createPlaylist(named: "Source", adding: [a.id, b.id, a.id, c.id], duplicates: .addAnyway)
    let dest = try library.createPlaylist(named: "Destination", adding: [a.id])
    let original = library.playlists[0]
    let entries = original.entries
    let all = Set(entries.map(\.id))
    var queue = PlaybackQueue()
    queue.replace(with: [a, b, a, c], startingAtOffset: 2)
    let selectedQueueID = queue.currentEntryID
    #expect(queue.currentIndex == 2 && Set(queue.entries.map(\.id)).count == 4)
    let before = library.playlists
    try library.transferEntries(all, from: source, to: dest, moving: true, duplicates: .skipExisting)
    #expect(library.playlists[0].entries == [entries[0], entries[2]])
    #expect(library.playlists[1].trackIDs == [a.id, b.id, c.id])
    #expect(Array(library.playlists[1].entries.dropFirst()) == [entries[1], entries[3]])
    let undo = try #require(PlaylistMembershipUndo(before: before, after: library.playlists))
    try library.toggleFavorite(b.id)
    try library.renamePlaylist(source, to: "New name")
    try undo.apply(to: &library)
    #expect(library.playlists[0].entries == original.entries && library.playlists[1] == before[1])
    #expect(library.playlists[0].name == "New name" && library.favoriteIDs == [b.id])
    try library.transferEntries([entries[2].id], from: source, to: dest, moving: false, duplicates: .addAnyway)
    #expect(library.playlists[0].entries == entries && library.playlists[1].trackIDs == [a.id, a.id])
    try library.reorderEntries([entries[1].id, entries[3].id], in: source, before: entries[0].id)
    #expect(library.playlists[0].entries.map(\.id) == [entries[1], entries[3], entries[0], entries[2]].map(\.id))
    try library.removeEntries([entries[2].id], from: source)
    #expect(library.playlists[0].entries == [entries[1], entries[3], entries[0]])
    let baseline = library
    #expect(throws: PlaylistEditError.self) {
        try library.transferEntries(
            [entries[0].id, UUID()], from: source, to: dest, moving: true, duplicates: .addAnyway)
    }
    #expect(throws: PlaylistEditError.self) { try undo.apply(to: &library) }
    #expect(library == baseline)
    #expect(queue.currentIndex == 2 && queue.currentEntryID == selectedQueueID && queue.tracks == [a, b, a, c])
    let merged = try library.combinePlaylists([dest, source], named: "Merged", in: nil, duplicates: .addAnyway)
    #expect(library.playlists.last?.id == merged && library.playlists.last?.trackIDs == [a.id, a.id, b.id, c.id, a.id])
    let copied = try library.combinePlaylists([dest], named: "Copy", in: nil, duplicates: .addAnyway)
    #expect(library.playlists.last?.id == copied && library.playlists.last?.trackIDs == [a.id, a.id])
    let unique = try library.combinePlaylists([dest, source], named: "Unique", in: nil, duplicates: .skipExisting)
    #expect(library.playlists.last?.id == unique && library.playlists.last?.trackIDs == [a.id, b.id, c.id])
}

@Test func membershipUndoNeverResurrectsDeletedAudioOrOverwritesAnotherTouchedPlaylist() throws {
    let a = catalogTrack("A")
    let b = catalogTrack("B")
    var library = LibraryCatalog()
    for song in [a, b] { try library.insert(song) }
    let source = try library.createPlaylist(named: "Source", adding: [a.id])
    let dest = try library.createPlaylist(named: "Destination")
    let before = library.playlists
    let selected = Set(before[0].entries.map(\.id))
    try library.transferEntries(selected, from: source, to: dest, moving: true, duplicates: .addAnyway)
    let undo = try #require(PlaylistMembershipUndo(before: before, after: library.playlists))
    try library.addTrack(b.id, to: dest)
    let updated = library
    #expect(throws: PlaylistEditError.self) { try undo.apply(to: &library) }
    #expect(library == updated)
    let start = library.playlists
    try library.removeEntries(Set(start[1].entries.map(\.id)), from: dest)
    let removeUndo = try #require(PlaylistMembershipUndo(before: start, after: library.playlists))
    try library.remove(a.id)
    let remaining = library
    #expect(throws: PlaylistEditError.self) { try removeUndo.apply(to: &library) }
    #expect(library == remaining)
}

@Test func scopedSelectionOnTenThousandOccurrencesAndExplicitShuffleKeepTheTappedCopy() throws {
    let a = catalogTrack("Amber")
    let b = catalogTrack("Blue")
    let c = catalogTrack("Clear")
    var library = LibraryCatalog()
    for song in [a, b, c] { try library.insert(song) }
    let tracks = (0..<10_000).map { $0.isMultiple(of: 2) ? a : b }
    let id = try library.createPlaylist(named: "Large", adding: tracks.map(\.id), duplicates: .addAnyway)
    let playlist = library.playlists[0]
    let hits = try TrackQuery(text: "Blue", sort: .title).results(in: tracks)
    let projected = playlist.projectedEntries(for: hits)
    #expect(projected.count == 5_000 && projected == playlist.entries.filter { $0.trackID == b.id })
    let selectAllVisible = Set(projected.map(\.id))
    try library.removeEntries(selectAllVisible, from: id)
    #expect(library.playlists[0].entries == playlist.entries.filter { $0.trackID == a.id } && library.tracks.count == 3)

    var queue = PlaybackQueue()
    queue.startCollection([a, b, c], shuffled: true)
    let hidden = ShufflePolicy(mode: .standard, hiddenTrackIDs: [a.id])
    queue.replace(with: [a, b, a, c], startingAtOffset: 2, policy: hidden)
    let chosen = queue.currentEntryID
    #expect(queue.current?.id == a.id && queue.entries.count == 3)
    queue.toggleShuffle()
    #expect(queue.tracks == [b, a, c] && queue.currentIndex == 1 && queue.currentEntryID == chosen)
    let saved = PlaybackBookmark(queue: queue, position: 3)
    let restored = try saved.restore(using: [a, b, c])
    #expect(restored.queue.currentEntryID == chosen && restored.position == 3)
}

@Test func movesResolveLegacyOccurrenceCollisionsAndNewPlaylistUndoKeepsItsContainer() throws {
    let song = catalogTrack()
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    let left = try catalog.createPlaylist(named: "Left")
    let right = try catalog.createPlaylist(named: "Right")
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as? [String: Any])
    json["version"] = 1
    json["playlists"] = catalog.playlists.map { list in
        ["id": list.id.uuidString, "name": list.name, "trackIDs": [song.id.uuidString]] as [String: Any]
    }
    catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: json))
    try catalog.transferEntries([song.id], from: left, to: right, moving: true, duplicates: .addAnyway)
    #expect(catalog.playlists[0].entries.isEmpty)
    #expect(catalog.playlists[1].trackIDs == [song.id, song.id])
    let ids = catalog.playlists[1].entries.map(\.id)
    #expect(ids[0] == song.id && ids[1] != song.id)
    let before = catalog.playlists
    let new = try catalog.createPlaylist(named: "New")
    try catalog.transferEntries([ids[1]], from: right, to: new, moving: true, duplicates: .addAnyway)
    let undo = try #require(PlaylistMembershipUndo(before: before, after: catalog.playlists))
    try undo.apply(to: &catalog)
    #expect(catalog.playlists[1] == before[1] && catalog.playlists[2].id == new && catalog.playlists[2].entries.isEmpty)
}
