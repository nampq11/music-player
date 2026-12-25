import Foundation
import Testing

@testable import PlayerCore

@Test func storageUsageCountsRecognizedFileBytesNotCatalogEstimates() async throws {
    let manager = FileManager.default
    let tmp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let one = catalogTrack("Stored")
    let missing = catalogTrack("Missing")
    var catalog = LibraryCatalog()
    try catalog.insert(one)
    try catalog.insert(missing)
    try store.save(catalog)
    let catalogSize = try Data(contentsOf: store.index).count
    let copy = try #require(store.audioURL(for: one))
    try Data(repeating: 0, count: 17).write(to: copy)
    try Data(repeating: 0, count: 3).write(to: store.artworkURL(for: one.id))
    let unindexed = store.music.appendingPathComponent("\(UUID()).wav")
    try Data(repeating: 0, count: 9).write(to: unindexed)
    try Data(repeating: 0, count: 99).write(to: store.music.appendingPathComponent("unknown.wav"))
    let source = tmp.appendingPathComponent("Original.wav")
    try Data(repeating: 0, count: 7).write(to: source)
    try manager.createSymbolicLink(at: store.artworkURL(for: missing.id), withDestinationURL: source)
    let staging = store.music.appendingPathComponent("\(UUID()).wav", isDirectory: true)
    try manager.createDirectory(at: staging, withIntermediateDirectories: false)
    try Data(repeating: 0, count: 33).write(to: staging.appendingPathComponent("audio.wav"))
    let checkpoint = store.root.appendingPathComponent("playback.json")
    try Data(repeating: 0, count: 11).write(to: checkpoint)
    let usage = try await store.usage(for: catalog.tracks)
    #expect(usage.audioBytes == 17 && usage.audioBytesByTrack == [one.id: 17])
    #expect(usage.artworkBytes == 3 && usage.unindexedBytes == 9 && usage.lyricsBytes == 0)
    #expect(usage.catalogBytes == Int64(catalogSize + 11) && usage.totalBytes == Int64(catalogSize + 40))
    #expect(usage.unavailableEntries == 2)
    #expect(!manager.fileExists(atPath: store.root.appendingPathComponent("Lyrics").path))
    let lyrics = store.root.appendingPathComponent("Lyrics", isDirectory: true)
    try manager.createDirectory(at: lyrics, withIntermediateDirectories: false)
    try Data(repeating: 0, count: 5).write(to: lyrics.appendingPathComponent("\(one.id).lrc"))
    try Data(repeating: 0, count: 2).write(to: lyrics.appendingPathComponent("\(UUID()).lrc"))
    let withLyrics = try await store.usage(for: catalog.tracks)
    #expect(withLyrics.lyricsBytes == 5 && withLyrics.unindexedBytes == 11)
    #expect(withLyrics.totalBytes == usage.totalBytes + 7)
    #expect(try Data(contentsOf: source).count == 7 && manager.fileExists(atPath: unindexed.path))
}

@Test func bulkRemovalCommitsBeforePartialCleanupAndRestoresOnlySurvivingOccurrences() async throws {
    let manager = FileManager.default
    let tmp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let songs = [catalogTrack("First"), catalogTrack("Keep"), catalogTrack("Second")]
    let removed = [songs[0], songs[2]]
    let source = tmp.appendingPathComponent("Original.wav")
    let original = Data([0, 0, 0, 0])
    try original.write(to: source)
    var catalog = LibraryCatalog()
    try catalog.createPlaylist(named: "Saved")
    for track in songs {
        try catalog.insert(track)
        try catalog.toggleFavorite(track.id)
        try catalog.addTrack(track.id, to: catalog.playlists[0].id)
        catalog.recordPlay(track.id)
        try original.write(to: store.artworkURL(for: track.id))
        let audio = try #require(store.audioURL(for: track))
        if track == removed[0] {
            try manager.createSymbolicLink(at: audio, withDestinationURL: source)
        } else {
            try original.write(to: audio)
        }
    }
    try store.save(catalog)
    var queue = PlaybackQueue()
    queue.replace(with: [songs[0], songs[0], songs[1], songs[2]], startingAt: songs[0].id)
    let bookmark = PlaybackBookmark(queue: queue, position: 2)
    let ids = Set(removed.map(\.id)).union([UUID()])  // A stale selection must not touch anything unrelated.
    let committed = try store.commitRemoval(ids, from: catalog)
    #expect(committed.removed == removed)
    #expect(committed.catalog == (try store.load()))
    let keep = songs[1]
    #expect(committed.catalog.tracks == [keep])
    #expect(committed.catalog.playlists[0].trackIDs == [keep.id])
    #expect(committed.catalog.favoriteIDs == [keep.id] && committed.catalog.history.map(\.trackID) == [keep.id])
    // Simulate termination after catalog commit and before cleanup.
    #expect(manager.fileExists(atPath: store.artworkURL(for: removed[0].id).path))
    let restored = try bookmark.restore(using: store.load().tracks)
    #expect(restored.queue.tracks == [keep] && restored.position == 0 && restored.requiresSnapshot)
    #expect(await store.discardRemovedTracks(committed.removed) == 1)
    #expect(try Data(contentsOf: source) == original)
    #expect(manager.fileExists(atPath: try #require(store.audioURL(for: removed[0])).path))
    #expect(!manager.fileExists(atPath: store.artworkURL(for: removed[0].id).path))
    #expect(!manager.fileExists(atPath: try #require(store.audioURL(for: removed[1])).path))
    #expect(!manager.fileExists(atPath: store.artworkURL(for: removed[1].id).path))
    #expect(try Data(contentsOf: #require(store.audioURL(for: keep))) == original)
    #expect(try store.load() == committed.catalog)
}

@Test func blockedCatalogCommitDoesNotStartRemovalAndReplacedDirectoriesAreRefused() async throws {
    let manager = FileManager.default
    let tmp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let outside = tmp.appendingPathComponent("Originals", isDirectory: true)
    try manager.createDirectory(at: outside, withIntermediateDirectories: false)
    let song = catalogTrack()
    let audio = try #require(store.audioURL(for: song))
    let bytes = Data([0, 0, 0, 0])
    try bytes.write(to: audio)
    try bytes.write(to: store.artworkURL(for: song.id))
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    try store.save(catalog)
    let catalogBackup = outside.appendingPathComponent("Preserved.sqlite3")
    let saved = try Data(contentsOf: store.index)
    try manager.moveItem(at: store.index, to: catalogBackup)
    try manager.createSymbolicLink(at: store.index, withDestinationURL: catalogBackup)
    #expect(throws: CatalogError.invalidIndex) { try store.commitRemoval([song.id], from: catalog) }
    #expect(try Data(contentsOf: catalogBackup) == saved && Data(contentsOf: audio) == bytes)
    #expect(try Data(contentsOf: store.artworkURL(for: song.id)) == bytes)
    try manager.removeItem(at: store.index)
    let missingTarget = outside.appendingPathComponent("Missing.sqlite3")
    try manager.createSymbolicLink(at: store.index, withDestinationURL: missingTarget)
    #expect(throws: CatalogError.invalidIndex) { try store.commitRemoval([song.id], from: catalog) }
    #expect(!manager.fileExists(atPath: missingTarget.path))
    #expect(try manager.destinationOfSymbolicLink(atPath: store.index.path) == missingTarget.path)
    try manager.removeItem(at: store.index)
    try manager.createDirectory(at: store.index, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try store.commitRemoval([song.id], from: catalog) }
    #expect(try Data(contentsOf: audio) == bytes)
    try manager.removeItem(at: store.index)
    try manager.moveItem(at: catalogBackup, to: store.index)
    // A replaced parent directory must never redirect cleanup to originals.
    let external = outside.appendingPathComponent(song.fileName)
    try bytes.write(to: external)
    try manager.removeItem(at: store.music)
    try manager.createSymbolicLink(at: store.music, withDestinationURL: outside)
    await #expect(throws: CatalogError.invalidIndex) { try await store.usage(for: catalog.tracks) }
    let committed = try store.commitRemoval([song.id], from: catalog)
    #expect(await store.discardRemovedTracks(committed.removed) == 1)
    #expect(try Data(contentsOf: external) == bytes)
    #expect(!manager.fileExists(atPath: store.artworkURL(for: song.id).path))
    #expect(try store.load().tracks.isEmpty)
}
