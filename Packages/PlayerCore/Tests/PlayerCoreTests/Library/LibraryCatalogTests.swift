import Foundation
import Testing

@testable import PlayerCore

private func fixture(_ title: String = "Song", hash: String? = nil, artist: String = "Artist", album: String = "Album")
    -> Track
{
    let id = UUID()
    return Track(
        id: id, fileName: "\(id).wav", title: title, artist: artist, album: album,
        duration: 5, format: "WAV", byteCount: 4, contentHash: hash)
}

@Test func legacyArrayLoadsWithoutRewritingAndVersionedRoundTripPreservesReferences() throws {
    let a = fixture("A")
    let legacy = try JSONEncoder().encode([a])
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: legacy)
    #expect(catalog.tracks == [a])
    #expect(catalog.playlists.isEmpty)
    try catalog.createPlaylist(named: "Road trip")
    try catalog.addTrack(a.id, to: catalog.playlists[0].id)
    try catalog.toggleFavorite(a.id)
    catalog.recordPlay(a.id)
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog)) == catalog)
}

@Test func identityIsContentBasedNotTitleBasedAndLegacyDuplicatesRemainReadable() throws {
    var catalog = LibraryCatalog()
    let a = fixture("Same title", hash: String(repeating: "a", count: 64))
    let b = fixture("Different name", hash: String(repeating: "a", count: 64))
    let c = fixture("Same title", hash: String(repeating: "c", count: 64))
    try catalog.insert(a)
    #expect(throws: CatalogError.duplicateTrack) { try catalog.insert(b) }
    try catalog.insert(c)
    #expect(catalog.tracks == [a, c])
    let legacy = try JSONEncoder().encode([fixture(), fixture()])
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: legacy).tracks.count == 2)
}

@Test func playlistNamesMembershipAndOrderAreStable() throws {
    var catalog = LibraryCatalog()
    #expect(throws: CatalogError.invalidName) { try catalog.createPlaylist(named: " \n") }
    try catalog.createPlaylist(named: "  Road  ")
    #expect(throws: CatalogError.duplicateName) { try catalog.createPlaylist(named: "ROAD") }
    let id = try #require(catalog.playlists.first?.id)
    try catalog.renamePlaylist(id, to: "Drive")
    let songs = [fixture("First"), fixture("Second"), fixture("Third"), fixture("Fourth")]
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

@Test func deletionCascadesAndHistoryRetainsRepeatedPlaysSeparatelyFromRecents() throws {
    var catalog = LibraryCatalog()
    let a = fixture("A")
    let b = fixture("B")
    for song in [a, b] { try catalog.insert(song) }
    try catalog.createPlaylist(named: "Favorites for the road")
    let playlist = catalog.playlists[0].id
    try catalog.toggleFavorite(a.id)
    try catalog.addTrack(a.id, to: playlist)
    try catalog.addTrack(b.id, to: playlist)
    for song in [a, b, a] { catalog.recordPlay(song.id) }
    #expect(catalog.history.map(\.trackID) == [a.id, b.id, a.id])
    #expect(catalog.recentlyPlayed == [a, b])
    try catalog.remove(a.id)
    #expect(catalog.favoriteIDs.isEmpty)
    #expect(catalog.history.map(\.trackID) == [b.id])
    #expect(catalog.playlists[0].trackIDs == [b.id])
    #expect(catalog.tracks == [b])
    for _ in 0...LibraryCatalog.historyLimit { catalog.recordPlay(b.id) }
    #expect(catalog.history.count == LibraryCatalog.historyLimit)
    catalog.clearHistory()
    #expect(catalog.recentlyPlayed.isEmpty)
}

@Test func rejectsUnsafeLegacyRecordsAndUnknownOrDanglingCatalogs() throws {
    let song = fixture()
    let bad = Track(
        id: song.id, fileName: "../private.wav", title: "X", artist: "Y", album: "Z",
        duration: 5, format: "WAV", byteCount: 4)
    let foreign = Track(
        id: song.id, fileName: "\(UUID()).wav", title: "X", artist: "Y", album: "Z",
        duration: 5, format: "WAV", byteCount: 4)
    for tracks in [[bad], [foreign], [song, song]] {
        #expect(throws: CatalogError.invalidIndex) {
            try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(tracks))
        }
    }
    #expect(throws: CatalogError.unknownVersion) {
        try JSONDecoder().decode(LibraryCatalog.self, from: Data(#"{"version":99}"#.utf8))
    }
    let dangling =
        #"{"version":1,"tracks":[],"playlists":[],"favoriteIDs":["00000000-0000-0000-0000-000000000000"],"history":[]}"#
    #expect(throws: CatalogError.invalidIndex) {
        try JSONDecoder().decode(LibraryCatalog.self, from: Data(dangling.utf8))
    }
}

@Test func storageCopiesOriginalBytesAtomicallyWritesIndexAndDeletesOnlyOwnedCopies() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let source = tmp.appendingPathComponent("input.wav")
    let bytes = Data([0, 0, 0, 0])
    try bytes.write(to: source)
    let song = fixture()
    let copy = try store.copyOriginal(at: source, to: song.id, fileExtension: "wav")
    #expect(copy == store.audioURL(for: song))
    #expect(try Data(contentsOf: copy) == bytes)
    #expect(throws: (any Error).self) { try store.copyOriginal(at: source, to: song.id, fileExtension: "wav") }
    var catalog = try store.load()
    try catalog.insert(song)
    try store.save(catalog)
    #expect(try store.load() == catalog)
    let unrelated = store.music.appendingPathComponent("unrelated.wav")
    try bytes.write(to: unrelated)
    try catalog.remove(song.id)
    try store.save(catalog)
    try store.discard(song)
    #expect(!FileManager.default.fileExists(atPath: copy.path))
    #expect(try Data(contentsOf: source) == bytes)
    #expect(try Data(contentsOf: unrelated) == bytes)
    #expect(try store.load().tracks.isEmpty)
}

@Test func corruptIndexAndSymlinkedSourcesAreNotSilentlyAccepted() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let files = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let original = Data("not-a-catalog".utf8)
    try original.write(to: files.index)
    #expect(throws: (any Error).self) { try files.load() }
    #expect(try Data(contentsOf: files.index) == original)
    let link = tmp.appendingPathComponent("input.wav")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: files.index)
    #expect(throws: CatalogError.invalidIndex) { try files.copyOriginal(at: link, to: UUID(), fileExtension: "wav") }
    #expect(try Data(contentsOf: files.index) == original)
}

@Test func legacyZeroSampleRateIsUnknownButVersionedInvalidPropertiesStillFailClosed() throws {
    let a = fixture("No reported rate")
    let b = fixture("Known rate")
    func original(_ track: Track, rate: Double) -> [String: Any] {
        [
            "id": track.id.uuidString, "fileName": track.fileName, "title": track.title,
            "artist": track.artist, "album": track.album, "duration": track.duration,
            "format": track.format, "byteCount": track.byteCount, "sampleRate": rate,
        ]
    }
    let raw = [original(a, rate: 0), original(b, rate: 44_100)]
    let old = try JSONSerialization.data(withJSONObject: raw)
    let catalog = try JSONDecoder().decode(LibraryCatalog.self, from: old)
    #expect(catalog.tracks.map(\.id) == [a.id, b.id])
    #expect(catalog.tracks[0].sampleRate == nil)
    #expect(catalog.tracks[1].sampleRate == 44_100)
    let fields: [String: Any] = ["version": 1, "tracks": raw, "playlists": [], "favoriteIDs": [], "history": []]
    let versioned = try JSONSerialization.data(withJSONObject: fields)
    #expect(throws: CatalogError.invalidIndex) { try JSONDecoder().decode(LibraryCatalog.self, from: versioned) }
}

@Test func aReplacedManagedFileCannotReadOrDeleteASymlinkTarget() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let files = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let song = fixture()
    let original = tmp.appendingPathComponent("original")
    let bytes = Data([0, 1, 2, 3])
    try bytes.write(to: original)
    let managed = try #require(files.audioURL(for: song))
    try FileManager.default.createSymbolicLink(at: managed, withDestinationURL: original)
    #expect(files.readableAudioURL(for: song) == nil)
    #expect(throws: CatalogError.invalidIndex) { try files.discard(song) }
    #expect(try Data(contentsOf: original) == bytes)
}

@Test func artworkIsReadBackOnlyFromBoundedRegularFiles() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let files = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let image = files.artworkURL(for: fixture().id)
    #expect(LibraryStorage.artworkData(at: image) == nil)
    let bytes = Data([1, 2, 3])
    try bytes.write(to: image)
    #expect(LibraryStorage.artworkData(at: image, maxBytes: 3) == bytes)
    #expect(LibraryStorage.artworkData(at: image, maxBytes: 2) == nil)
    let original = tmp.appendingPathComponent("original")
    try Data([4, 5]).write(to: original)
    try FileManager.default.removeItem(at: image)
    try FileManager.default.createSymbolicLink(at: image, withDestinationURL: original)
    #expect(LibraryStorage.artworkData(at: image) == nil)
    try FileManager.default.removeItem(at: image)
    try FileManager.default.createDirectory(at: image, withIntermediateDirectories: false)
    #expect(LibraryStorage.artworkData(at: image) == nil)
}

@Test func albumGroupingAndSequencingUsesTagsNotPerformerOrTitle() {
    func song(
        _ title: String, _ artist: String, disc: UInt16? = nil, index: UInt16? = nil,
        albumArtist: String? = "Guests", cover: Bool = false
    ) -> Track {
        let id = UUID()
        return Track(
            id: id, fileName: "\(id).m4a", title: title, artist: artist, album: "Sessions", duration: 2,
            format: "M4A", byteCount: 100, artworkAvailable: cover,
            albumTags: AlbumTags(artist: albumArtist, disc: disc, track: index))
    }
    let opening = song("Zulu", "A", index: 1)
    let next = song("Alpha", "B", disc: 1, index: 2, cover: true)
    let missing = song("Bonus", "C")
    let nextDisc = song("Intro", "B", disc: 2, index: 1)
    let tie1 = song("Bonus", "E")
    let separate = song("Same release name", "Solo", index: 1, albumArtist: nil)
    let songs = [nextDisc, separate, next, missing, opening, tie1]
    let bonus = [missing, tie1].sorted { $0.id.uuidString < $1.id.uuidString }
    let expected = [opening, next] + bonus + [nextDisc]
    let album = AlbumKey(opening)
    #expect(album == AlbumKey(next) && album != AlbumKey(separate))
    #expect(album.tracks(in: songs) == expected)
    #expect(album.tracks(in: Array(songs.reversed())) == expected)
    #expect(AlbumKey.inPlaybackOrder(songs) == expected + [separate])
    #expect(AlbumKey.representatives(in: songs).map(\.value) == [next, separate])
    #expect(artistCounts(in: songs).map(\.key) == ["A", "B", "C", "E", "Solo"])
    #expect(tracksInArtistOrder(songs) == [opening, next, nextDisc, missing, tie1, separate])
    #expect(opening.matches("guEsTs") && !separate.matches("Guests"))
}

@Test func indicesAcceptID3AndITunesRepresentationsWithoutInventingValues() throws {
    #expect(AlbumTags.number(from: " 03/12\n") == 3)
    #expect(AlbumTags.number(from: "65535") == UInt16.max)
    for bad in ["", "0", "-1", "1.2", "+1", "1/", "/12", "9/2", "1/0", "9/10/11", "65536", "side A", "１２"] {
        #expect(AlbumTags.number(from: bad) == nil)
    }
    #expect(AlbumTags.number(from: Data([0, 0, 0, 2, 0, 3])) == 2)
    #expect(AlbumTags.number(from: Data([0, 0, 1, 1, 0, 0, 0, 0])) == 257)
    for bad: [UInt8] in [[2], [1, 0, 0, 1, 0, 1], [0, 0, 0, 0, 0, 4], [0, 0, 0, 3, 0, 1], [0, 0, 0, 1, 0, 1, 1, 1]] {
        #expect(AlbumTags.number(from: Data(bad)) == nil)
    }
    #expect(AlbumTags(artist: "  Band  ", disc: 0, track: 0) == AlbumTags(artist: "Band"))
    #expect(AlbumTags(artist: "Bad\u{0}Tag") == AlbumTags())
    #expect(
        try JSONDecoder().decode(AlbumTags.self, from: Data(#"{"artist":"  ","disc":-1,"track":false}"#.utf8))
            == AlbumTags())
}

@Test func oversizedAlbumArtistIsRejectedBeforeNormalizationAndOnCatalogReload() throws {
    let oversized = "a" + String(repeating: "\u{0301}", count: 2048)
    #expect(oversized.count == 1 && oversized.utf8.count > 4096)
    #expect(AlbumTags(artist: oversized).artist == nil)
    #expect(AlbumTags(artist: String(repeating: "🎵", count: 1024)).artist != nil)
    #expect(AlbumTags(artist: String(repeating: "a", count: 1025)).artist == nil)
    let encoded = try JSONEncoder().encode(["artist": oversized])
    #expect(try JSONDecoder().decode(AlbumTags.self, from: encoded).artist == nil)
}

@Test func legacyAlbumRefreshUpdatesOnlyMissingTagsAndKeepsPersonalAndPlaybackIdentity() throws {
    let old = fixture("Legacy")
    let removed = fixture("Removed")
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([old, removed]))
    try catalog.createPlaylist(named: "Saved")
    try catalog.addTrack(old.id, to: catalog.playlists[0].id)
    try catalog.toggleFavorite(old.id)
    catalog.recordPlay(old.id)
    let original = try JSONEncoder().encode(catalog)
    #expect(!String(decoding: original, as: UTF8.self).contains("albumTags"))
    catalog = try JSONDecoder().decode(LibraryCatalog.self, from: original)
    var queue = PlaybackQueue()
    queue.replace(with: [old], startingAt: old.id)
    let checkpoint = PlaybackBookmark(queue: queue, position: 3)
    let playlist = catalog.playlists
    let history = catalog.history
    let tags = AlbumTags(artist: "Compiled", disc: 1, track: 3)
    try catalog.remove(removed.id)
    catalog.applyAlbumTags([old.id: tags, removed.id: AlbumTags()])
    catalog.applyAlbumTags([old.id: AlbumTags(artist: "Stale")])
    let saved = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog))
    #expect(saved.tracks.map(\.id) == [old.id] && saved.tracks[0].fileName == old.fileName)
    #expect(saved.tracks[0].albumTags == tags && saved.favoriteIDs == [old.id])
    #expect(saved.playlists == playlist && saved.history == history)
    let restored = try checkpoint.restore(using: saved.tracks)
    #expect(restored.queue.currentEntryID == queue.currentEntryID && restored.queue.current?.albumTags == tags)
    #expect(restored.position == 3 && !restored.requiresSnapshot)
}

@Test func folderDiscoveryKeepsOnlySupportedRegularFilesAndNeverFollowsLinks() throws {
    let files = FileManager.default
    let temporary = files.temporaryDirectory.standardizedFileURL.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    let root = temporary.appendingPathComponent("Selected", isDirectory: true)
    let nested = root.appendingPathComponent("Album", isDirectory: true)
    let other = temporary.appendingPathComponent("Outside", isDirectory: true)
    try files.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temporary) }
    try files.createDirectory(at: other, withIntermediateDirectories: true)
    let song = root.appendingPathComponent("First.wav")
    let second = nested.appendingPathComponent("Second.FLAC")
    let outside = other.appendingPathComponent("Private.wav")
    let hidden = root.appendingPathComponent(".Hidden", isDirectory: true)
    try files.createDirectory(at: hidden, withIntermediateDirectories: false)
    for file in [
        song, second, outside, root.appendingPathComponent("Readme.txt"),
        root.appendingPathComponent(".Hidden.wav"), hidden.appendingPathComponent("Skipped.wav"),
    ] {
        try Data([0, 0]).write(to: file)
    }
    try files.createSymbolicLink(at: root.appendingPathComponent("Link.wav"), withDestinationURL: outside)
    try files.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: other)

    var selection = ImportSelection()
    selection.scan(root)
    selection.scan(song)
    #expect(selection.total == 6)
    #expect(selection.unsupported == 1 && selection.failed == 2)
    #expect(selection.files.count == 3)
    #expect(Set(selection.files.map(\.url.lastPathComponent)) == ["First.wav", "Second.FLAC"])
    for file in selection.files { try file.validateFile(at: file.url) }

    let selected = try #require(selection.files.first { $0.url.lastPathComponent == "Second.FLAC" })
    #expect(throws: CatalogError.invalidIndex) { try selected.validateFile(at: outside) }
    let viaLink = URL(fileURLWithPath: root.path + "/Link/../Outside/Private.wav")
    #expect(throws: CatalogError.invalidIndex) { try selected.validateFile(at: viaLink) }
    try files.removeItem(at: nested)
    try files.createSymbolicLink(at: nested, withDestinationURL: other)
    // The same path could now name a regular file outside the selected folder.
    #expect(throws: CatalogError.invalidIndex) {
        try selected.validateFile(at: nested.appendingPathComponent("Private.wav"))
    }
    #expect(try Data(contentsOf: outside) == Data([0, 0]))

    var invalid = ImportSelection()
    invalid.scan(root.appendingPathComponent("Link"))
    invalid.scan(root.appendingPathComponent("Missing"))
    #expect(invalid.failed == 2 && invalid.files.isEmpty)
}

@Test func relativeFileURLsPreserveContainmentWithoutNormalizingAwayTraversal() throws {
    let manager = FileManager.default
    let parent = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: parent) }
    let folder = parent.appendingPathComponent("Selected", isDirectory: true)
    let nested = folder.appendingPathComponent("Album", isDirectory: true)
    let sibling = parent.appendingPathComponent("Selected-other", isDirectory: true)
    try manager.createDirectory(at: nested, withIntermediateDirectories: true)
    try manager.createDirectory(at: sibling, withIntermediateDirectories: true)
    let bytes = Data([0, 0])
    try bytes.write(to: folder.appendingPathComponent("First.wav"))
    try bytes.write(to: nested.appendingPathComponent("Second.wav"))
    let outside = sibling.appendingPathComponent("Outside.wav")
    try bytes.write(to: outside)
    let directoryURL = URL(fileURLWithPath: folder.path + "/", isDirectory: true)
    let relative = try #require(URL(string: "Album/Second.wav", relativeTo: directoryURL))
    let discovered = ImportSource(relative, folder: directoryURL)
    try discovered.validateFile(at: relative)
    try discovered.validateFile(at: nested.appendingPathComponent("Second.wav"))
    let dot = try #require(URL(string: "Album/../First.wav", relativeTo: directoryURL))
    #expect(!ImportSource.hasSafePath(dot))
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: dot) }
    let escaped = try #require(URL(string: "../Selected-other/Outside.wav", relativeTo: directoryURL))
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: escaped) }
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: outside) }
}

@Test func folderScanReportsItsBoundInsteadOfClaimingTheWholeTreeWasRead() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.standardizedFileURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    for index in 1...4 {
        try Data([0]).write(to: root.appendingPathComponent("Sample-\(index).wav"))
    }
    var selection = ImportSelection(limit: 3)
    selection.scan(root)
    #expect(selection.limitReached && selection.files.count == 2 && selection.total == 2)
    selection.scan(root.appendingPathComponent("Sample-4.wav"))
    #expect(selection.files.count == 2)
    var empty = ImportSelection()
    empty.scan(root.appendingPathComponent("Missing"))
    #expect(empty.failed == 1)
}

@Test func storageUsageCountsRecognizedFileBytesNotCatalogEstimates() async throws {
    let manager = FileManager.default
    let tmp = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let one = fixture("Stored")
    let missing = fixture("Missing")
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
    let songs = [fixture("First"), fixture("Keep"), fixture("Second")]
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
    let song = fixture()
    let audio = try #require(store.audioURL(for: song))
    let bytes = Data([0, 0, 0, 0])
    try bytes.write(to: audio)
    try bytes.write(to: store.artworkURL(for: song.id))
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    let catalogBackup = outside.appendingPathComponent("library.json")
    let saved = try JSONEncoder().encode(catalog)
    try saved.write(to: catalogBackup)
    try manager.createSymbolicLink(at: store.index, withDestinationURL: catalogBackup)
    #expect(throws: CatalogError.invalidIndex) { try store.commitRemoval([song.id], from: catalog) }
    #expect(try Data(contentsOf: catalogBackup) == saved && Data(contentsOf: audio) == bytes)
    #expect(try Data(contentsOf: store.artworkURL(for: song.id)) == bytes)
    try manager.removeItem(at: store.index)
    let missingTarget = outside.appendingPathComponent("Missing.json")
    try manager.createSymbolicLink(at: store.index, withDestinationURL: missingTarget)
    #expect(throws: CatalogError.invalidIndex) { try store.commitRemoval([song.id], from: catalog) }
    #expect(!manager.fileExists(atPath: missingTarget.path))
    #expect(try manager.destinationOfSymbolicLink(atPath: store.index.path) == missingTarget.path)
    try manager.removeItem(at: store.index)
    try manager.createDirectory(at: store.index, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try store.commitRemoval([song.id], from: catalog) }
    #expect(try Data(contentsOf: audio) == bytes)
    try manager.removeItem(at: store.index)
    try store.save(catalog)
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

// Portable checks use a stand-in checksum. The Apple-native smoke exercises CryptoKit SHA-256 and real file reads.
private let backupChecksum = String(repeating: "c", count: 64)

private func recordedDigest(_ track: Track) -> LibraryBackup.Fingerprint? {
    track.contentHash.map { ($0, track.byteCount) }
}

@Test func backupRoundTripRemapsReimportsAndCommitsOnlyTheConfirmedOrganization() throws {
    let a = fixture("First", hash: String(repeating: "a", count: 64))
    let b = fixture("Second", hash: String(repeating: "b", count: 64))
    var source = LibraryCatalog()
    for song in [a, b] { try source.insert(song) }
    try source.createPlaylist(named: "Two")
    try source.createPlaylist(named: "Empty")
    let list = source.playlists[0].id
    for id in [b.id, a.id] { try source.addTrack(id, to: list) }
    try source.toggleFavorite(a.id)
    let backup = try LibraryBackup(catalog: source, songOrder: .album, fingerprint: recordedDigest)
    let data = try backup.encoded { _ in backupChecksum }
    let decoded = try LibraryBackup(reading: data) { _ in backupChecksum }
    let newA = fixture("Different title after reimport", hash: a.contentHash)
    let newB = fixture("Reimported second", hash: b.contentHash)
    let other = fixture("Only on this device", hash: String(repeating: "d", count: 64))
    var current = LibraryCatalog()
    for song in [newB, other, newA] { try current.insert(song) }
    current.recordPlay(other.id)
    try current.toggleFavorite(other.id)
    try current.createPlaylist(named: "Device playlist")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LibraryStorage(at: root)
    try store.save(current)
    let original = try Data(contentsOf: store.index)
    let preview = try decoded.preview(in: current, fingerprint: recordedDigest)
    #expect(preview.missing.isEmpty && preview.songCount == 2 && preview.favoriteCount == 1)
    #expect(preview.playlistCount == 2 && preview.songOrder == .album)
    #expect(try Data(contentsOf: store.index) == original)  // A canceled preview did not touch storage.
    var changed = current
    try changed.toggleFavorite(newB.id)
    #expect(throws: BackupError.stale) { try preview.restore(replacing: changed, in: store) }
    #expect(try Data(contentsOf: store.index) == original)
    let restored = try preview.restore(replacing: current, in: store)
    #expect(restored.tracks == current.tracks && restored.history == current.history)
    #expect(restored.playlists.map(\.id) == source.playlists.map(\.id))
    #expect(restored.playlists.map(\.name) == ["Two", "Empty"])
    #expect(restored.playlists.map(\.trackIDs) == [[newB.id, newA.id], []])
    #expect(restored.favoriteIDs == [newA.id] && restored.songOrder == .album)
    #expect(try store.load() == restored)
}

@Test func backupValidatesChecksumsIdentitiesNamesReferencesFieldsAndSize() throws {
    let song = fixture(hash: String(repeating: "a", count: 64))
    let id = song.id.uuidString
    let item: [String: Any] = [
        "id": id, "title": "Title", "artist": "AC/DC", "album": "A/B",
        "sha256": String(repeating: "a", count: 64), "byteCount": 4,
    ]
    let list: [String: Any] = ["id": UUID().uuidString, "name": "My list", "trackIDs": [id]]
    let valid: [String: Any] = ["songs": [item], "playlists": [list], "favorites": [id], "songOrder": "Title"]
    func reading(_ overrides: [String: Any] = [:], digest: String = backupChecksum) throws -> LibraryBackup {
        let manifest = try JSONSerialization.data(withJSONObject: valid.merging(overrides) { _, new in new })
        let object: [String: Any] = ["version": 1, "sha256": digest, "manifest": manifest.base64EncodedString()]
        return try LibraryBackup(reading: JSONSerialization.data(withJSONObject: object)) { _ in backupChecksum }
    }
    _ = try reading()  // Slashes in titles and artists are ordinary text, not paths.
    #expect(throws: BackupError.checksum) { try reading(digest: String(repeating: "b", count: 64)) }
    #expect(throws: BackupError.checksum) { try reading(digest: "bad-digest") }
    for version in [0, 4] {
        let unknown = try JSONEncoder().encode(["version": version])
        #expect(throws: BackupError.version) { try LibraryBackup(reading: unknown) { _ in backupChecksum } }
    }
    for fields: [String: Any] in [
        ["path": "../Music/test.wav"], ["songOrder": "Anything"], ["songs": [item, item]], ["playlists": [list, list]],
        ["favorites": [id, id]], ["favorites": [UUID().uuidString]],
        ["playlists": [list.merging(["name": " "]) { _, v in v }]],
        ["songs": [item.merging(["fileName": "../unused.wav"]) { _, v in v }]],
        ["songs": [item, item.merging(["id": UUID().uuidString, "byteCount": 8]) { _, v in v }]],
        ["songs": [item.merging(["sha256": "invalid"]) { _, v in v }]],
        ["songs": [item.merging(["byteCount": -1]) { _, v in v }]],
        ["playlists": [list.merging(["trackIDs": [id, id]]) { _, v in v }]],
        ["playlists": [list.merging(["trackIDs": [UUID().uuidString]]) { _, v in v }]],
        ["playlists": [list, list.merging(["id": UUID().uuidString, "name": "MY LIST"]) { _, v in v }]],
        ["playlists": [list.merging(["path": "../unused.json"]) { _, v in v }]],
    ] {
        #expect(throws: BackupError.invalid) { try reading(fields) }
    }
    #expect(throws: BackupError.invalid) { try LibraryBackup(reading: Data([0, 1])) { _ in backupChecksum } }
    #expect(throws: BackupError.tooLarge) {
        try LibraryBackup(reading: Data(repeating: 0, count: LibraryBackup.maxFileBytes + 1)) { _ in backupChecksum }
    }
    #expect(throws: BackupError.tooLarge) { try reading(["favorites": Array(repeating: id, count: 50_001)]) }
}

@Test func missingAmbiguousAndMismatchedOriginalsNeverOverwriteTheLibrary() throws {
    var source = LibraryCatalog()
    let legacy = fixture("Old import")
    try source.insert(legacy)
    let digest = String(repeating: "1", count: 64)
    #expect(throws: BackupError.unreadableOriginal) {
        try LibraryBackup(catalog: source, songOrder: .title) { _ in nil }
    }
    let backup = try LibraryBackup(catalog: source, songOrder: .title) { _ in (digest, legacy.byteCount) }
    var local = LibraryCatalog()
    let wrongBytes = fixture("Old import", hash: String(repeating: "2", count: 64))
    try local.insert(wrongBytes)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    try storage.save(local)
    let originalIndex = try Data(contentsOf: storage.index)
    let preview = try backup.preview(in: local, fingerprint: recordedDigest)
    #expect(preview.missing.map(\.id) == [legacy.id])
    #expect(throws: BackupError.missingOriginals) { try preview.restore(replacing: local, in: storage) }
    #expect(try Data(contentsOf: storage.index) == originalIndex)
    for fingerprint: LibraryBackup.Fingerprint in [(String(repeating: "2", count: 64), 4), (digest, 3)] {
        #expect(throws: BackupError.conflictingIdentity) {
            try backup.preview(in: source) { _ in fingerprint }
        }
    }
    #expect(try backup.preview(in: source) { _ in nil }.missing.map(\.id) == [legacy.id])
    var duplicates = LibraryCatalog()
    try duplicates.insert(fixture("Spelling one"))
    try duplicates.insert(fixture("Spelling two"))
    #expect(throws: BackupError.conflictingIdentity) {
        try backup.preview(in: duplicates) { _ in (digest, 4) }
    }
    #expect(try Data(contentsOf: storage.index) == originalIndex)
}

@Test func failedBackupCommitPreservesThePreviousIndexAndHealthyMemory() throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    let storage = try LibraryStorage(at: temp.appendingPathComponent("Active"))
    var current = LibraryCatalog()
    try current.createPlaylist(named: "Keep")
    let original = current
    try storage.save(current)
    let before = try Data(contentsOf: storage.index)
    let empty = try LibraryBackup(catalog: LibraryCatalog(), songOrder: .artist, fingerprint: recordedDigest)
    let preview = try empty.preview(in: current, fingerprint: recordedDigest)
    // Make the destination unavailable without relying on Unix permission bits or modifying the healthy index.
    let held = temp.appendingPathComponent("Unavailable")
    try FileManager.default.moveItem(at: storage.root, to: held)
    try Data([0]).write(to: storage.root)
    #expect(throws: (any Error).self) { current = try preview.restore(replacing: current, in: storage) }
    #expect(current == original)
    #expect(try Data(contentsOf: held.appendingPathComponent("library.json")) == before)
}

@Test func legacyByteMatchesKeepAllSurvivingIdentitiesAfterConcurrentRemoval() async throws {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let storage = try LibraryStorage(at: temporary)
    let first = fixture("Legacy first")
    let second = fixture("Legacy second")
    let different = fixture("Different content")
    let modern = fixture("Has hash", hash: String(repeating: "a", count: 64))
    let candidate = fixture("New import", hash: String(repeating: "b", count: 64))
    let original = Data([0, 0, 0, 0])
    var catalog = LibraryCatalog()
    for track in [first, second, different, modern, candidate] {
        let file = try #require(storage.audioURL(for: track))
        try (track == different ? Data([1, 0, 0, 0]) : original).write(to: file)
        if track != candidate { try catalog.insert(track) }
    }
    let matches = try await storage.matchingLegacyTracks(for: candidate, among: catalog.tracks)
    #expect(matches == [first.id, second.id])
    try catalog.remove(first.id)  // The first match disappeared while the worker was comparing files.
    #expect(catalog.tracks.contains { matches.contains($0.id) })
    try catalog.remove(second.id)
    #expect(!catalog.tracks.contains { matches.contains($0.id) })
}

@Test func backupPreservesLegacyDuplicateIdentitiesWithoutGuessingAfterReimport() throws {
    // The original array-only catalog allowed distinct song IDs for identical bytes.
    let first = fixture("Legacy first")
    let second = fixture("Legacy second")
    var source = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([first, second]))
    try source.createPlaylist(named: "Preserve both")
    let playlistID = try #require(source.playlists.first?.id)
    try source.addTrack(second.id, to: playlistID)
    try source.addTrack(first.id, to: playlistID)
    try source.toggleFavorite(second.id)
    let digest = String(repeating: "a", count: 64)
    let fingerprint: (Track) throws -> LibraryBackup.Fingerprint? = { ($0.contentHash ?? digest, $0.byteCount) }
    let original = try LibraryBackup(catalog: source, songOrder: .artist, fingerprint: fingerprint)
    let exported = try original.encoded { _ in backupChecksum }
    let backup = try LibraryBackup(reading: exported) { _ in backupChecksum }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let storage = try LibraryStorage(at: directory)
    let preserved = try backup.preview(in: source, fingerprint: fingerprint).restore(replacing: source, in: storage)
    #expect(preserved.playlists.first?.trackIDs == [second.id, first.id])
    #expect(preserved.favoriteIDs == [second.id])
    #expect(try storage.load() == preserved)

    // A sole exact reimport cannot safely stand in for both old occurrences.
    let reimport = fixture("Reimport", hash: digest)
    var fresh = LibraryCatalog()
    try fresh.insert(reimport)
    try storage.save(fresh)
    let before = try Data(contentsOf: storage.index)
    #expect(throws: BackupError.conflictingIdentity) {
        try backup.preview(in: fresh, fingerprint: fingerprint)
    }
    #expect(try Data(contentsOf: storage.index) == before)

    // One stable-ID match and one distinct candidate are sufficient to establish the other mapping.
    var partlyPreserved = LibraryCatalog()
    try partlyPreserved.insert(first)
    try partlyPreserved.insert(reimport)
    let restored = try backup.preview(in: partlyPreserved, fingerprint: fingerprint).restore(
        replacing: partlyPreserved, in: storage)
    #expect(restored.playlists.first?.trackIDs == [reimport.id, first.id])
    #expect(restored.favoriteIDs == [reimport.id])

    // An unmatched stable ID stays missing, never silently aliases the other legacy track.
    let missing = try backup.preview(in: source) { song in
        song.id == second.id ? nil : (digest, song.byteCount)
    }
    #expect(missing.missing.map(\.id) == [second.id])
}

@Test func backupRejectsOversizedLocalMembershipAndTextBeforeSerialization() throws {
    var catalog = LibraryCatalog()
    let songs = (0..<1_000).map { fixture("Fixture \($0)", hash: String(format: "%064x", $0)) }
    for song in songs { try catalog.insert(song) }
    let members = songs.map { PlaylistEntry(id: UUID(), trackID: $0.id) }
    let playlists = (0..<225).map { index in
        Playlist(id: UUID(), name: "List \(index)", entries: members, folderID: nil)
    }
    catalog.restoreOrganization(playlists: playlists, favorites: [], order: .title)
    // 225,000 quoted UUID memberships alone require more than 8 MiB. The arrays share storage in this fixture.
    #expect(throws: BackupError.tooLarge) {
        try LibraryBackup(catalog: catalog, songOrder: .title, fingerprint: recordedDigest)
    }

    var longLabels = LibraryCatalog()
    let title = String(repeating: "界", count: 5_460)  // 16,380 UTF-8 bytes, within the per-label limit.
    for index in 0..<520 {
        try longLabels.insert(fixture(title, hash: String(format: "%064x", index)))
    }
    // All individual labels fit; their aggregate cannot fit in the manifest even before escaping.
    #expect(throws: BackupError.tooLarge) {
        try LibraryBackup(catalog: longLabels, songOrder: .title, fingerprint: recordedDigest)
    }
}

@Test func pinsPersistOrderAndGroupIdentityWithoutChangingFavoritesOrPlaylists() throws {
    let a = fixture("One")
    let b = fixture("Two")
    var catalog = LibraryCatalog()
    try catalog.insert(a)
    try catalog.insert(b)
    try catalog.createPlaylist(named: "Listening")
    let playlistID = try #require(catalog.playlists.first?.id)
    try catalog.addTrack(a.id, to: playlistID)
    try catalog.setPinned(true, target: .song(a.id))
    try catalog.setPinned(true, target: .album(a.id))
    try catalog.setPinned(true, target: .album(b.id))
    try catalog.setPinned(true, target: .artist(b.id))
    try catalog.setPinned(true, target: .artist(a.id))
    try catalog.setPinned(true, target: .playlist(playlistID))
    try catalog.setPinned(true, target: .favorites)
    try catalog.setPinned(true, target: .recent)
    #expect(catalog.pins.count == 6)
    #expect(catalog.isPinned(.album(b.id)))
    #expect(catalog.isPinned(.artist(a.id)))
    #expect(catalog.favoriteIDs.isEmpty)
    #expect(catalog.playlists.first?.trackIDs == [a.id])
    #expect(catalog.history.isEmpty)
    let ids = catalog.pins.map(\.id)
    catalog.movePins(fromOffsets: IndexSet(integer: 0), toOffset: ids.count)
    #expect(catalog.pins.map(\.id) == Array(ids.dropFirst()) + [ids[0]])
    catalog.movePins(fromOffsets: IndexSet(integer: 99), toOffset: 0)
    #expect(catalog.pins.last?.id == ids[0])
    try catalog.renamePlaylist(playlistID, to: "Renamed")
    #expect(catalog.isPinned(.playlist(playlistID)))
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog)) == catalog)
    try catalog.setPinned(false, target: .album(b.id))
    #expect(!catalog.isPinned(.album(a.id)))
    #expect(throws: CatalogError.notFound) { try catalog.setPinned(true, target: .song(UUID())) }
}

@Test func pinAnchorsFollowMetadataAndReanchorAfterDeletion() throws {
    let a = fixture("One", artist: "First")
    let b = fixture("Two", artist: "Second")
    let c = fixture("Three", artist: "First")
    var catalog = LibraryCatalog()
    for track in [a, b, c] { try catalog.insert(track) }
    try catalog.setPinned(true, target: .album(a.id))
    try catalog.setPinned(true, target: .album(b.id))
    try catalog.setPinned(true, target: .artist(a.id))
    try catalog.setPinned(true, target: .song(a.id))
    let albumID = try #require(catalog.pins.first?.id)
    let artistID = catalog.pins[2].id
    catalog.applyAlbumTags([
        a.id: AlbumTags(artist: "Compilation"),
        b.id: AlbumTags(artist: "Compilation"),
        c.id: AlbumTags(artist: "Compilation"),
    ])
    #expect(catalog.pins.count == 3)
    #expect(catalog.pins.first?.id == albumID)
    #expect(catalog.isPinned(.album(c.id)))
    try catalog.remove(a.id)
    #expect(catalog.pins.map(\.id) == [albumID, artistID])
    #expect(catalog.pins.map(\.target) == [.album(b.id), .artist(c.id)])
    try catalog.remove(b.id)
    #expect(catalog.pins.first?.target == .album(c.id))
    try catalog.remove(c.id)
    #expect(catalog.pins.isEmpty)
}

@Test func pinsRejectMalformedReferencesAndSurviveOldCatalogs() throws {
    let track = fixture()
    var catalog = LibraryCatalog()
    try catalog.insert(track)
    try catalog.createPlaylist(named: "Saved")
    let playlist = try #require(catalog.playlists.first)
    try catalog.setPinned(true, target: .song(track.id))
    try catalog.setPinned(true, target: .playlist(playlist.id))
    try catalog.setPinned(true, target: .recent)
    catalog.restoreOrganization(playlists: [], favorites: [], order: .title)
    #expect(catalog.pins.map(\.target) == [.song(track.id), .recent])
    let legacy = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([track]))
    #expect(legacy.pins.isEmpty)
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as? [String: Any])
    json.removeValue(forKey: "pins")
    #expect(
        try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: json)).pins.isEmpty)
    let valid = try #require(catalog.pins.first)
    for invalid in [
        [valid, valid],
        [valid, LibraryPin(id: UUID(), target: valid.target)],
        [LibraryPin(id: UUID(), target: .album(UUID()))],
        [LibraryPin(id: UUID(), target: .playlist(playlist.id))],
    ] {
        json["pins"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(invalid))
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: CatalogError.invalidIndex) { try JSONDecoder().decode(LibraryCatalog.self, from: data) }
    }
}

@Test func largePinCatalogRoundTripsWithoutArbitraryPinLimit() throws {
    let tracks = (0..<10_000).map { fixture("Synthetic \($0)") }
    let catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(tracks))
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as? [String: Any])
    let pins = tracks.map { LibraryPin(id: UUID(), target: .song($0.id)) }
    json["pins"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(pins))
    var restored = try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(restored.pins == pins)
    let removed = Set(tracks.prefix(100).map(\.id))
    #expect(restored.removeTracks(removed).count == 100)
    #expect(restored.pins.count == 9_900)
    #expect(restored.pins.first == pins[100])
}

@Test func folderMovesReorderSiblingsAndPromoteContentsWithoutChangingPlaybackReferences() throws {
    var catalog = LibraryCatalog()
    let song = fixture()
    try catalog.insert(song)
    let first = try catalog.createFolder(named: "First")
    let group = try catalog.createFolder(named: "Group")
    let child = try catalog.createFolder(named: "Child", in: group)
    let nested = try catalog.createFolder(named: "Nested", in: child)
    let last = try catalog.createFolder(named: "Last")
    try catalog.createPlaylist(named: "Day", in: group)
    let day = try #require(catalog.playlists.first?.id)
    try catalog.createPlaylist(named: "Night")
    let night = try #require(catalog.playlists.last?.id)
    try catalog.movePlaylist(night, toFolder: child)
    for id in [day, night] { try catalog.addTrack(song.id, to: id) }
    try catalog.setPinned(true, target: .playlist(day))
    try catalog.toggleFavorite(song.id)
    catalog.recordPlay(song.id)
    let original = catalog

    #expect(throws: PlaylistFolderError.duplicateName) { try catalog.renameFolder(group, to: " FIRST ") }
    #expect(throws: PlaylistFolderError.invalidName) { try catalog.createFolder(named: "Bad\nname") }
    #expect(throws: CatalogError.notFound) { try catalog.createFolder(named: "No parent", in: UUID()) }
    #expect(throws: PlaylistFolderError.invalidMove) { try catalog.moveFolder(group, into: nested) }
    #expect(throws: PlaylistFolderError.invalidMove) { try catalog.moveFolder(group, into: group) }
    #expect(throws: CatalogError.notFound) { try catalog.moveFolder(child, into: UUID()) }
    #expect(throws: CatalogError.notFound) { try catalog.movePlaylist(day, toFolder: UUID()) }
    #expect(throws: CatalogError.notFound) { try catalog.createPlaylist(named: "No parent", in: UUID()) }
    catalog.reorderFolders(in: nil, fromOffsets: IndexSet(integer: 99), toOffset: 0)
    #expect(catalog == original)

    try catalog.renameFolder(group, to: " Weekends ")
    #expect(catalog.folders.first { $0.id == group }?.name == "Weekends")
    try catalog.moveFolder(group, into: first)
    #expect(catalog.folders(in: first).map(\.id) == [group])
    #expect(catalog.excludedFolderDestinations(for: first) == [first, group, child, nested])
    try catalog.moveFolder(group, into: nil)
    #expect(catalog.folders(in: nil).map(\.id) == [first, last, group])
    catalog.reorderFolders(in: nil, fromOffsets: IndexSet(integer: 2), toOffset: 1)
    #expect(catalog.folders(in: nil).map(\.id) == [first, group, last])
    try catalog.deleteFolder(child)
    #expect(catalog.folders(in: group).map(\.id) == [nested])
    #expect(catalog.playlists.map(\.folderID) == [group, group])
    try catalog.movePlaylist(night, toFolder: nested)
    try catalog.deleteFolder(group)
    #expect(catalog.folders(in: nil).map(\.id) == [first, nested, last])
    #expect(catalog.playlists.map(\.folderID) == [nil, nested])
    try catalog.movePlaylist(night, toFolder: nil)
    #expect(catalog.playlists.map(\.id) == [day, night] && catalog.playlists.allSatisfy { $0.folderID == nil })
    #expect(catalog.playlists.map(\.trackIDs) == [[song.id], [song.id]])
    #expect(catalog.tracks == original.tracks && catalog.pins == original.pins)
    #expect(catalog.favoriteIDs == original.favoriteIDs && catalog.history == original.history)
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog)) == catalog)
}

@Test func folderCatalogMigratesFlatPlaylistsAndRejectsConflictingIDsCyclesAndDanglingReferences() throws {
    var old = LibraryCatalog()
    try old.createPlaylist(named: "Existing")
    let playlist = try #require(old.playlists.first)
    try old.setPinned(true, target: .playlist(playlist.id))
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
    json.removeValue(forKey: "folders")
    json["version"] = 1
    json["playlists"] = [["id": playlist.id.uuidString, "name": playlist.name, "trackIDs": []]] as [[String: Any]]
    func reading(_ folders: [[String: String]]? = nil, playlistFolder: UUID? = nil) throws -> LibraryCatalog {
        var copy = json
        copy["folders"] = folders
        if let playlistFolder {
            copy["playlists"] =
                [
                    [
                        "id": playlist.id.uuidString, "name": playlist.name, "trackIDs": [],
                        "folderID": playlistFolder.uuidString,
                    ]
                ] as [[String: Any]]
        }
        return try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: copy))
    }
    #expect(try reading() == old)
    let a = UUID()
    let b = UUID()
    let top = ["id": a.uuidString, "name": "Top"]
    let below = ["id": b.uuidString, "name": "Below", "parentID": a.uuidString]
    #expect(try reading([below, top], playlistFolder: b).playlists.first?.folderID == b)
    let invalids = [
        [top, top], [top, ["id": b.uuidString, "name": "tOP"]], [top, ["id": b.uuidString, "name": "\n"]],
        [top.merging(["parentID": a.uuidString]) { _, new in new }], [below],
        [below, top.merging(["parentID": b.uuidString]) { _, new in new }],
        [["id": playlist.id.uuidString, "name": "Playlist ID collision"]],
    ]
    for folders in invalids {
        #expect(throws: CatalogError.invalidIndex) { try reading(folders) }
    }
    #expect(throws: CatalogError.invalidIndex) { try reading([], playlistFolder: a) }
}

@Test func folderHierarchyValidationUsesNoRecursionForDeepParentChains() {
    var folders: [PlaylistFolder] = []
    for i in 0..<2_000 {
        folders.append(PlaylistFolder(id: UUID(), name: "Folder \(i)", parentID: folders.last?.id))
    }
    #expect(PlaylistFolder.isValidHierarchy(Array(folders.reversed()), playlists: []))
    let root = folders[0]
    folders[0] = PlaylistFolder(id: root.id, name: root.name, parentID: folders.last?.id)
    #expect(!PlaylistFolder.isValidHierarchy(folders, playlists: []))
}

@Test func folderBackupsRoundTripAndV1RestoresExplicitlyReplaceFoldersWithFlatOrganization() throws {
    let song = fixture(hash: String(repeating: "7", count: 64))
    var source = LibraryCatalog()
    try source.insert(song)
    try source.createPlaylist(named: "Travel")
    let playlist = try #require(source.playlists.first?.id)
    try source.addTrack(song.id, to: playlist)
    func backup(_ catalog: LibraryCatalog, version: Int) throws -> LibraryBackup {
        let backup = try LibraryBackup(catalog: catalog, songOrder: .album, fingerprint: recordedDigest)
        let data = try backup.encoded { _ in backupChecksum }
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["version"] as? Int == 3)
        // Build the actual historical wire format, not a v3 manifest with a relabeled envelope.
        let encoded = try #require(json["manifest"] as? String)
        let bytes = try #require(Data(base64Encoded: encoded))
        var manifest = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        if version == 1 { manifest.removeValue(forKey: "folders") }
        manifest["playlists"] = catalog.playlists.map { list -> [String: Any] in
            var result: [String: Any] = [
                "id": list.id.uuidString, "name": list.name, "trackIDs": list.trackIDs.map(\.uuidString),
            ]
            if let folder = list.folderID { result["folderID"] = folder.uuidString }
            return result
        }
        let legacy = try JSONSerialization.data(withJSONObject: manifest)
        let envelope: [String: Any] = [
            "version": version, "sha256": backupChecksum, "manifest": legacy.base64EncodedString(),
        ]
        return try LibraryBackup(reading: JSONSerialization.data(withJSONObject: envelope)) { _ in backupChecksum }
    }
    let v1 = try backup(source, version: 1)
    let root = try source.createFolder(named: "Trips")
    let leaf = try source.createFolder(named: "Summer", in: root)
    try source.movePlaylist(playlist, toFolder: leaf)
    let v2 = try backup(source, version: 2)
    let newSong = fixture("Reimport", hash: song.contentHash)
    var fresh = LibraryCatalog()
    try fresh.insert(newSong)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let storage = try LibraryStorage(at: directory)
    let preview = try v2.preview(in: fresh, fingerprint: recordedDigest)
    #expect(preview.folderCount == 2 && preview.missing.isEmpty)
    var restored = try preview.restore(replacing: fresh, in: storage)
    #expect(restored.folders == source.folders && restored.playlists.first?.folderID == leaf)
    #expect(restored.playlists.first?.trackIDs == [newSong.id] && restored.tracks == [newSong])
    #expect(try storage.load() == restored)
    try restored.setPinned(true, target: .playlist(playlist))
    let pins = restored.pins
    let older = try v1.preview(in: restored, fingerprint: recordedDigest)
    #expect(older.folderCount == 0)
    var changed = restored
    try changed.renameFolder(root, to: "Changed since preview")
    #expect(throws: BackupError.stale) { try older.restore(replacing: changed, in: storage) }
    let flat = try older.restore(replacing: restored, in: storage)
    #expect(flat.folders.isEmpty && flat.playlists.first?.folderID == nil)
    #expect(flat.playlists.first?.trackIDs == [newSong.id] && flat.pins == pins)
}

@Test func strictBackupVersionsRejectFolderSchemaSmugglingAndInvalidHierarchy() throws {
    let folderID = UUID().uuidString
    let list = ["id": UUID().uuidString, "name": "List", "trackIDs": [], "folderID": folderID] as [String: Any]
    let folder = ["id": folderID, "name": "Folder"]
    let base: [String: Any] = ["songs": [], "playlists": [list], "favorites": [], "songOrder": "Title"]
    func read(_ version: Int, folders: Any?) throws -> LibraryBackup {
        var manifest = base
        manifest["folders"] = folders
        let bytes = try JSONSerialization.data(withJSONObject: manifest)
        let envelope: [String: Any] = [
            "version": version, "sha256": backupChecksum, "manifest": bytes.base64EncodedString(),
        ]
        return try LibraryBackup(reading: JSONSerialization.data(withJSONObject: envelope)) { _ in backupChecksum }
    }
    _ = try read(2, folders: [folder])
    #expect(throws: BackupError.invalid) { try read(1, folders: [folder]) }
    #expect(throws: BackupError.invalid) { try read(1, folders: nil) }
    #expect(throws: BackupError.invalid) { try read(2, folders: nil) }
    #expect(throws: BackupError.invalid) { try read(2, folders: []) }
    #expect(throws: BackupError.invalid) { try read(2, folders: [folder, folder]) }
    #expect(throws: BackupError.invalid) {
        try read(2, folders: [folder.merging(["parentID": folderID]) { _, n in n }])
    }
    #expect(throws: BackupError.invalid) {
        try read(2, folders: [folder.merging(["path": "unexpected"]) { _, n in n }])
    }
    #expect(throws: BackupError.tooLarge) { try read(2, folders: Array(repeating: folder, count: 10_001)) }
}

@Test func skippingAutomaticPlayIsReversibleAndIndependentOfManualLibraryOrganization() throws {
    var catalog = LibraryCatalog()
    let a = fixture("A")
    let b = fixture("B")
    for track in [a, b] { try catalog.insert(track) }
    try catalog.toggleFavorite(a.id)
    try catalog.createPlaylist(named: "Both", adding: [a.id, b.id])
    try catalog.setHidden(true, trackID: a.id)
    try catalog.setHidden(true, trackID: a.id)
    #expect(catalog.hiddenTrackIDs == [a.id] && catalog.favoriteIDs == [a.id])
    #expect(catalog.tracks == [a, b] && catalog.playlists[0].trackIDs == [a.id, b.id])
    var queue = PlaybackQueue()
    #expect(queue.replace(with: catalog.tracks, startingAt: a.id) == a)
    let selected = queue.currentEntryID
    let entries = queue.entries
    let persisted = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog))
    #expect(persisted.hiddenTrackIDs == [a.id])
    catalog.restoreOrganization(playlists: [], favorites: [], order: .album)
    #expect(catalog.hiddenTrackIDs == [a.id])
    try catalog.setHidden(false, trackID: a.id)
    #expect(catalog.hiddenTrackIDs.isEmpty && queue.entries == entries && queue.currentEntryID == selected)
    try catalog.setHidden(true, trackID: b.id)
    try catalog.remove(b.id)
    #expect(catalog.hiddenTrackIDs.isEmpty)
    #expect(throws: CatalogError.notFound) { try catalog.setHidden(true, trackID: b.id) }
}

@Test func skipPreferencesMigrateAndRejectMissingTrackReferences() throws {
    let track = fixture()
    let legacy = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([track]))
    #expect(legacy.hiddenTrackIDs.isEmpty)
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
    json.removeValue(forKey: "hiddenTrackIDs")
    let oldVersionOne = try JSONSerialization.data(withJSONObject: json)
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: oldVersionOne).hiddenTrackIDs.isEmpty)
    json["hiddenTrackIDs"] = [UUID().uuidString]
    let invalid = try JSONSerialization.data(withJSONObject: json)
    #expect(throws: CatalogError.invalidIndex) { try JSONDecoder().decode(LibraryCatalog.self, from: invalid) }
}

@Test func batchPlaylistAdditionUsesSourceOrderAndIsAtomicForStaleSelections() throws {
    var catalog = LibraryCatalog()
    let a = fixture("A")
    let b = fixture("B")
    let c = fixture("C")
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

@Test func playlistUpgradePreservesLegacyOrderIdentityAndBytesUntilTheFirstSave() throws {
    let a = fixture("A")
    let b = fixture("B")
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
    let storage = try LibraryStorage(at: directory)
    let legacy = try JSONSerialization.data(withJSONObject: json)
    try legacy.write(to: storage.index)
    var migrated = try storage.load()
    #expect(try Data(contentsOf: storage.index) == legacy)
    #expect(try storage.load() == migrated)
    #expect(migrated.tracks == source.tracks && migrated.folders == source.folders && migrated.pins == source.pins)
    #expect(migrated.favoriteIDs == [a.id] && migrated.playlists[0].id == playlist)
    let first = migrated.playlists[0].entries
    #expect(first.map(\.id) == [b.id, a.id] && first.map(\.trackID) == [b.id, a.id])
    try migrated.addTracks([b.id], to: playlist, duplicates: .addAnyway)
    let repeated = migrated.playlists[0].entries
    #expect(repeated.prefix(2).elementsEqual(first) && Set(repeated.map(\.id)).count == 3)
    try storage.save(migrated)
    let next = try Data(contentsOf: storage.index)
    let fields = try #require(JSONSerialization.jsonObject(with: next) as? [String: Any])
    #expect(fields["version"] as? Int == 2)
    #expect(try storage.load() == migrated)

    for (version, fields): (Int, [String: Any]) in [
        (1, record.merging(["trackIDs": [b.id.uuidString, b.id.uuidString]]) { _, new in new }),
        (1, record.merging(["entries": []]) { _, new in new }),
        (2, record.merging(["entries": []]) { _, new in new }),
    ] {
        json["version"] = version
        json["playlists"] = [fields]
        let invalid = try JSONSerialization.data(withJSONObject: json)
        try invalid.write(to: storage.index)
        #expect(throws: CatalogError.invalidIndex) { try storage.load() }
        #expect(try Data(contentsOf: storage.index) == invalid)
    }
}

@Test func strictV3BackupPreservesOccurrencesAcrossReimportAndRejectsAmbiguousShapes() throws {
    let track = fixture(hash: String(repeating: "7", count: 64))
    let newTrack = fixture("Reimported", hash: track.contentHash)
    var source = LibraryCatalog()
    try source.insert(track)
    let list = try source.createPlaylist(named: "Repeated", adding: [track.id, track.id], duplicates: .addAnyway)
    let entries = source.playlists[0].entries
    let backup = try LibraryBackup(catalog: source, songOrder: .title, fingerprint: recordedDigest)
    let encoded = try backup.encoded { _ in backupChecksum }
    let decoded = try LibraryBackup(reading: encoded) { _ in backupChecksum }
    var fresh = LibraryCatalog()
    try fresh.insert(newTrack)
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let storage = try LibraryStorage(at: tmp)
    let result = try decoded.preview(in: fresh, fingerprint: recordedDigest).restore(replacing: fresh, in: storage)
    #expect(result.tracks == [newTrack] && result.playlists[0].id == list)
    #expect(result.playlists[0].entries.map(\.id) == entries.map(\.id))
    #expect(result.playlists[0].trackIDs == [newTrack.id, newTrack.id])
    var envelope = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let base64 = try #require(envelope["manifest"] as? String)
    let bytes = try #require(Data(base64Encoded: base64))
    let manifest = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let record = try #require((manifest["playlists"] as? [[String: Any]])?.first)
    let entry = try #require((record["entries"] as? [[String: String]])?.first)
    for (version, overrides): (Int, [String: Any]) in [
        (2, [:]), (3, ["trackIDs": []]), (3, ["entries": [entry, entry]]),
        (3, ["entries": [entry.merging(["path": "../unused"]) { _, n in n }]]),
        (3, ["entries": [entry.merging(["trackID": UUID().uuidString]) { _, n in n }]]),
        (3, ["entries": [["trackID": track.id.uuidString]]]),
    ] {
        var invalid = manifest
        invalid["playlists"] = [record.merging(overrides) { _, new in new }]
        envelope["version"] = version
        envelope["manifest"] = try JSONSerialization.data(withJSONObject: invalid).base64EncodedString()
        let data = try JSONSerialization.data(withJSONObject: envelope)
        #expect(throws: BackupError.invalid) { try LibraryBackup(reading: data) { _ in backupChecksum } }
        #expect(try storage.load() == result)
    }
}

@Test func bulkEditsPreserveOrderSkipPolicyAndIndependentQueueAndUndoAtomically() throws {
    let a = fixture("A")
    let b = fixture("B")
    let c = fixture("C")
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
    let a = fixture("A")
    let b = fixture("B")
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
    let a = fixture("Amber")
    let b = fixture("Blue")
    let c = fixture("Clear")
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
    let song = fixture()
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
