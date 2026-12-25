import Foundation
import Testing

@testable import PlayerCore

@Test func legacyArrayLoadsWithoutRewritingAndVersionedRoundTripPreservesReferences() throws {
    let a = catalogTrack("A")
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
    let a = catalogTrack("Same title", hash: String(repeating: "a", count: 64))
    let b = catalogTrack("Different name", hash: String(repeating: "a", count: 64))
    let c = catalogTrack("Same title", hash: String(repeating: "c", count: 64))
    try catalog.insert(a)
    #expect(throws: CatalogError.duplicateTrack) { try catalog.insert(b) }
    try catalog.insert(c)
    #expect(catalog.tracks == [a, c])
    let legacy = try JSONEncoder().encode([catalogTrack(), catalogTrack()])
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: legacy).tracks.count == 2)
}

@Test func deletionCascadesAndHistoryRetainsRepeatedPlaysSeparatelyFromRecents() throws {
    var catalog = LibraryCatalog()
    let a = catalogTrack("A")
    let b = catalogTrack("B")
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
    let song = catalogTrack()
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

@Test func legacyZeroSampleRateIsUnknownButVersionedInvalidPropertiesStillFailClosed() throws {
    let a = catalogTrack("No reported rate")
    let b = catalogTrack("Known rate")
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

@Test func skippingAutomaticPlayIsReversibleAndIndependentOfManualLibraryOrganization() throws {
    var catalog = LibraryCatalog()
    let a = catalogTrack("A")
    let b = catalogTrack("B")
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
    let track = catalogTrack()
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
