import Foundation
import Testing

@testable import PlayerCore

@Test func allSixSmartCollectionsUseKnownFactsAndStableOrdering() throws {
    let now = Date(timeIntervalSinceReferenceDate: 10_000_000)
    let old = now.addingTimeInterval(-90 * 86_400)
    let a = try collectionTrack(1, "A", genre: "Jazz", codec: "Apple Lossless (ALAC)", imported: now)
    let b = try collectionTrack(2, "B", codec: "AAC", imported: old)
    let c = try collectionTrack(3, "C", codec: "Linear PCM")
    let d = try collectionTrack(4, "D", codec: "FLAC", imported: now.addingTimeInterval(1))
    let library = ListeningLibrary(
        tracks: [d, b, a, c], favoriteIDs: [a.id, b.id, c.id],
        totals: [
            a.id: ListeningTotal(plays: 2, lastPlayed: now),
            b.id: ListeningTotal(plays: 4, lastPlayed: old),
            d.id: ListeningTotal(plays: 1, lastPlayed: now.addingTimeInterval(-30 * 86_400)),
        ])
    #expect(try library.songs(for: .recentlyAdded, now: now) == [a])
    #expect(try library.songs(for: .onRepeat, now: now) == [a])
    #expect(try library.songs(for: .forgottenFavorites, now: now) == [b])
    #expect(try library.songs(for: .neverPlayed, now: now) == [c])
    #expect(try library.songs(for: .lossless, now: now) == [a, c, d])
    #expect(try library.songs(for: .rediscover, now: now) == [b])
    let reset = ListeningLibrary(tracks: library.tracks, favoriteIDs: library.favoriteIDs, totals: [:])
    #expect(try reset.songs(for: .onRepeat, now: now).isEmpty)
    #expect(try reset.songs(for: .forgottenFavorites, now: now).isEmpty)
    #expect(try reset.songs(for: .rediscover, now: now).isEmpty)
    #expect(try reset.songs(for: .neverPlayed, now: now) == [a, b, c, d])
}

@Test func editableRulesSupportAndOrWithoutDuplicateMembershipOrMissingMetadataGuesses() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let a = try collectionTrack(1, "A", artist: "Ánh", genre: "Jazz", year: 2010, codec: "AAC")
    let b = try collectionTrack(2, "A", codec: "AAC")
    let c = try collectionTrack(3, "C")
    let library = ListeningLibrary(
        tracks: [b, a, c], favoriteIDs: [b.id],
        totals: [a.id: ListeningTotal(plays: 3, lastPlayed: now.addingTimeInterval(-31 * 86_400))])
    let all = try SmartPlaylist(
        name: "My rules", match: .all,
        rules: [
            .artist("anh"), .genre("jazz"), .year(2010), .codec("aac"), .favorite(false), .minimumPlays(3),
            .daysSincePlay(30),
        ])
    #expect(try library.songs(for: all, now: now) == [a])
    let any = try SmartPlaylist(name: "Shared", match: .any, rules: [.year(2010), .codec("AAC"), .favorite(true)])
    #expect(try library.songs(for: any, now: now) == [a, b])
    #expect(
        try library.songs(for: SmartPlaylist(name: "None", match: .all, rules: [.daysSincePlay(32)]), now: now).isEmpty)
}

@Test func versionedRulesValidateMigrateRenameAndDeleteWithoutTouchingSongsOrManualPlaylists() throws {
    let a = try collectionTrack(1, "A")
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([a]))
    #expect(catalog.smartPlaylists.isEmpty)
    try catalog.createPlaylist(named: "Manual")
    let original = try SmartPlaylist(name: " Drive ", match: .all, rules: [.favorite(true)])
    try catalog.saveSmartPlaylist(original)
    try catalog.setPinned(true, target: .smart(.saved(original.id)))
    try catalog.setPinned(true, target: .smart(.builtIn(.neverPlayed)))
    try catalog.setPinned(true, target: .smart(.saved(original.id)))
    #expect(catalog.pins.count == 2)
    #expect(throws: CatalogError.duplicateName) {
        try catalog.saveSmartPlaylist(SmartPlaylist(name: "drive", match: .all, rules: [.codec("AAC")]))
    }
    let renamed = try SmartPlaylist(id: original.id, name: "Night Drive", match: .any, rules: [.year(2012)])
    try catalog.saveSmartPlaylist(renamed)
    var restored = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog))
    #expect(restored == catalog && restored.smartPlaylists == [renamed])
    restored.deleteSmartPlaylist(original.id)
    #expect(restored.smartPlaylists.isEmpty && restored.tracks == [a] && restored.playlists == catalog.playlists)
    #expect(restored.pins.map(\.target) == [.smart(.builtIn(.neverPlayed))])
    var payload = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
    for (key, invalid): (String, Any) in [
        ("rules", [["networkScript", "unsupported"]]), ("rules", [["year", 2030, 2031]]), ("rules", [["genre", 4]]),
        ("rules", [["year", 0]]), ("rules", []), ("rules", Array(repeating: ["favorite", true] as [Any], count: 17)),
        ("version", 99), ("match", "maybe"), ("extra", true),
    ] {
        var altered = payload
        altered[key] = invalid
        let data = try JSONSerialization.data(withJSONObject: altered)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(SmartPlaylist.self, from: data) }
    }
    payload.removeValue(forKey: "rules")
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(SmartPlaylist.self, from: JSONSerialization.data(withJSONObject: payload))
    }
}

@Test func smartResultsAreUniqueAndStableAcrossLargeCatalogInputOrders() throws {
    let songs = try (0..<4096).map { try collectionTrack($0, "Same", genre: $0.isMultiple(of: 2) ? "Soul" : nil) }
    let rule = try SmartPlaylist(name: "Soul", match: .any, rules: [.genre("soul"), .favorite(true)])
    let library = ListeningLibrary(tracks: songs.reversed(), favoriteIDs: [songs[0].id], totals: [:])
    let result = try library.songs(for: rule)
    #expect(result == songs.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element))
}

@Test func smartPlaylistsObserveLiveCatalogListeningAfterClearAndTrackRemoval() throws {
    let a = try collectionTrack(81, "First")
    let b = try collectionTrack(82, "Second")
    var catalog = LibraryCatalog()
    try catalog.insert(a)
    try catalog.insert(b)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    catalog.recordPlay(a.id, on: now)
    catalog.recordPlay(a.id, on: now)
    #expect(try catalog.listeningLibrary.songs(for: .onRepeat, now: now) == [a])
    catalog.clearHistory()
    #expect(try catalog.listeningLibrary.songs(for: .neverPlayed, now: now) == [a, b])
    try catalog.remove(a.id)
    #expect(try catalog.listeningLibrary.songs(for: .neverPlayed, now: now) == [b])
}
