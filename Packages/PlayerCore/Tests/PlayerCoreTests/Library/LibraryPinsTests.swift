import Foundation
import Testing

@testable import PlayerCore

@Test func pinsPersistOrderAndGroupIdentityWithoutChangingFavoritesOrPlaylists() throws {
    let a = catalogTrack("One")
    let b = catalogTrack("Two")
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
    let a = catalogTrack("One", artist: "First")
    let b = catalogTrack("Two", artist: "Second")
    let c = catalogTrack("Three", artist: "First")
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
    let track = catalogTrack()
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
    let tracks = (0..<10_000).map { catalogTrack("Synthetic \($0)") }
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

@Test func metadataEditsKeepBothPinsWhenTheFormerGroupStillExists() throws {
    let a1 = catalogTrack("A1", artist: "A", album: "One")
    let a2 = catalogTrack("A2", artist: "A", album: "One")
    let b = catalogTrack("B", artist: "B", album: "Two")
    var catalog = LibraryCatalog()
    for track in [a1, a2, b] { try catalog.insert(track) }
    for target: LibraryPinTarget in [.artist(a1.id), .artist(b.id), .album(a1.id), .album(b.id)] {
        try catalog.setPinned(true, target: target)
    }
    let ids = catalog.pins.map(\.id)
    try catalog.setMetadataOverrides(MetadataValues([.artist: "B", .album: "Two"]), for: a1.id)
    #expect(catalog.pins.map(\.id) == ids)
    #expect(catalog.pins.map(\.target) == [.artist(a2.id), .artist(b.id), .album(a2.id), .album(b.id)])
    try catalog.setMetadataOverrides(nil, for: a1.id)
    #expect(catalog.pins.map(\.id) == ids)
    #expect(catalog.isPinned(.artist(a1.id)) && catalog.isPinned(.artist(b.id)))
    #expect(catalog.isPinned(.album(a1.id)) && catalog.isPinned(.album(b.id)))
}

@Test func metadataTrueGroupMergeKeepsEarliestPinAndNonGroupingEditsKeepAnchor() throws {
    let a = catalogTrack("A", artist: "A")
    let b = catalogTrack("B", artist: "B")
    var catalog = LibraryCatalog()
    for track in [a, b] { try catalog.insert(track) }
    try catalog.setPinned(true, target: .artist(a.id))
    try catalog.setPinned(true, target: .artist(b.id))
    let before = catalog.pins
    try catalog.setMetadataOverrides(MetadataValues([.composer: "Composer"]), for: a.id)
    #expect(catalog.pins == before)
    try catalog.setMetadataOverrides(MetadataValues([.artist: "B"]), for: a.id)
    #expect(catalog.pins == [before[0]])
    try catalog.setMetadataOverrides(nil, for: a.id)
    #expect(catalog.pins.map(\.id) == [before[0].id])
    #expect(catalog.pins.map(\.target) == [.artist(b.id)])
    #expect(!catalog.isPinned(.artist(a.id)) && catalog.isPinned(.artist(b.id)))
}
