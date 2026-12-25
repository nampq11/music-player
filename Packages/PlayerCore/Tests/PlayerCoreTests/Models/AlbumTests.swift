import Foundation
import Testing

@testable import PlayerCore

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
    let old = catalogTrack("Legacy")
    let removed = catalogTrack("Removed")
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
