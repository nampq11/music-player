import Foundation
import PlayerCore
import Testing

private func sample(
    _ title: String, artist: String = "Soloist", album: String = "Studies", genre: String? = nil,
    year: Int? = nil, codec: String? = nil, seconds: Double = 180, addedAt: Date? = nil
) -> Track {
    let id = UUID()
    return Track(
        id: id, fileName: "\(id).m4a", title: title, artist: artist, album: album,
        duration: seconds, format: "M4A", byteCount: 32, codec: codec,
        descriptiveTags: DescriptiveTags(genre: genre, releaseYear: year), addedAt: addedAt)
}

@Test func unicodeSearchRanksExactPrefixSubstringAndOneBoundedTypo() throws {
    let exact = sample("Đường")
    let prefix = sample("Đường phố")
    let infix = sample("Một con đường")
    let fuzzy = sample("Đuogn")
    let unrelated = sample("Dưxxxg")
    let reverse = [unrelated, fuzzy, infix, prefix, exact]
    for spelling in ["DUONG", "đường", "đường", "ĐƯỜNG"] {
        let hits = try TrackQuery(text: spelling).results(in: reverse)
        #expect(hits == [exact, prefix, infix, fuzzy])
    }
    let mixed = sample("Étude", artist: "Αθήνα")
    #expect(try TrackQuery(text: "αθηνα").results(in: [mixed]) == [mixed])
    #expect(try TrackQuery(text: "etud").results(in: [mixed]) == [mixed])
    #expect(try TrackQuery(text: "south").results(in: [sample("Sotuh trip")]).count == 1)
    #expect(try TrackQuery(text: "ax").results(in: [sample("ab")]).isEmpty)
    #expect(try TrackQuery(text: String(repeating: "a", count: 513)).results(in: reverse).isEmpty)
    let a = sample("Twin")
    let b = sample("Twin")
    let ties = try TrackQuery(text: "twin").results(in: [a, b])
    #expect(try TrackQuery(text: "twin").results(in: [b, a]) == ties)
    #expect(ties.map(\.id.uuidString) == [a.id.uuidString, b.id.uuidString].sorted())
}

@Test func sharedTrackFiltersCombineAndNeverInventMissingFacts() throws {
    let day = Date(timeIntervalSinceReferenceDate: 400)
    let a = sample("First", artist: "Đỏ", genre: "Cổ điển", year: 2020, codec: "AAC", seconds: 100, addedAt: day)
    let b = sample("Unknown", artist: "Đỏ", seconds: 100)
    let c = sample("Third", genre: "Jazz", year: 2018, codec: "Apple Lossless (ALAC)", seconds: 200, addedAt: day)
    let library = [b, c, a]
    let filters: [TrackFilter] = [
        .artist("do"), .album("Studies"), .genre("Co Dien"), .year(2020),
        .favorite(true), .codec("aac"), .format("m4a"), .duration(min: 100, max: 100), .addedSince(day),
    ]
    #expect(try TrackQuery(filters: filters).results(in: library, favoriteIDs: [a.id]) == [a])
    for filter in filters {
        #expect(try JSONDecoder().decode(TrackFilter.self, from: JSONEncoder().encode(filter)) == filter)
        #expect(filter.matches(a, favoriteIDs: [a.id]))
    }
    #expect(try TrackQuery(filters: [.codec("M4A")]).results(in: library).isEmpty)
    #expect(try TrackQuery(filters: [.addedSince(day)]).results(in: library) == [c, a])
    #expect(try TrackQuery(sort: .year).results(in: library) == [c, a, b])
    #expect(try TrackQuery(sort: .duration).results(in: library) == [a, b, c])
    #expect(try TrackQuery(sort: .newest).results(in: library) == [a, c, b])
    #expect(try TrackQuery(sort: .favorites).results(in: library, favoriteIDs: [b.id]).first == b)
    let invalid: [TrackFilter] = [.year(99), .duration(min: 6, max: 2), .duration(min: nil, max: nil), .genre(" ")]
    for filter in invalid {
        #expect(!filter.isValid)
        #expect(!filter.matches(a, favoriteIDs: []))
        #expect(try TrackQuery(filters: [filter]).results(in: library).isEmpty)
    }
}

@Test func searchScopesMatchVisibleOrderWithoutMutatingSavedPlaylistOrPlayback() throws {
    let a = sample("Zinc", genre: "Jazz", seconds: 23)
    let b = sample("Alto", genre: "Pop", seconds: 52)
    let c = sample("Bass", genre: "Jazz", seconds: 10)
    let playlist = [a, b, c]
    var queue = PlaybackQueue()
    queue.startCollection([b], shuffled: false)
    let initialQueue = queue.entries
    let query = TrackQuery(filters: [.genre("Jazz")], sort: .duration)
    let sorted = try query.playbackScopes(in: playlist)
    #expect(sorted.results == [c, a])
    #expect(sorted.fullCollection == [c, a, b])
    let saved = try TrackQuery(filters: [.genre("Jazz")], sort: .collection).playbackScopes(in: playlist)
    #expect(saved.results == [a, c])
    #expect(saved.fullCollection == playlist)
    #expect(try TrackQuery(text: "not present").playbackScopes(in: playlist).fullCollection == playlist)
    #expect(queue.entries == initialQueue)
    queue.startCollection(sorted.results, shuffled: false)
    #expect(queue.entries.map(\.track.id) == [c.id, a.id])
    #expect(playlist == [a, b, c])
}

@Test func albumSortUsesTheSameReleaseIdentityAndDiscSequenceAsTheAlbumScreen() throws {
    func song(_ title: String, _ artist: String, _ disc: UInt16, _ number: UInt16) -> Track {
        let id = UUID()
        return Track(
            id: id, fileName: "\(id).wav", title: title, artist: artist, album: "Sessions",
            duration: 1, format: "WAV", byteCount: 0, albumTags: AlbumTags(disc: disc, track: number))
    }
    let tracks = [song("Z", "A", 1, 2), song("A", "A", 1, 3), song("B", "A", 2, 1), song("C", "B", 1, 1)]
    #expect(try TrackQuery(sort: .album).results(in: Array(tracks.reversed())) == AlbumKey.inPlaybackOrder(tracks))
}

@Test func legacySearchMetadataIsUnknownUntilASafeRefreshCompletes() throws {
    let original = sample("Before")
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
    object.removeValue(forKey: "addedAt")
    object.removeValue(forKey: "descriptiveTags")
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: [object]))
    #expect(catalog.tracks.first?.descriptiveTags == nil)
    #expect(catalog.tracks.first?.addedAt == nil)
    catalog.applyDescriptiveTags([original.id: DescriptiveTags(genre: "Jazz", releaseYear: 2020)])
    catalog.applyDescriptiveTags([original.id: DescriptiveTags(genre: "Other", releaseYear: 2021)])
    let restored = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog))
    #expect(restored.tracks.first?.genre == "Jazz")
    #expect(restored.tracks.first?.releaseYear == 2020)
    #expect(restored.tracks.first?.addedAt == nil)
    try catalog.remove(original.id)
    catalog.applyDescriptiveTags([original.id: DescriptiveTags()])
    #expect(catalog.tracks.isEmpty)
    #expect(DescriptiveTags.genreName(String(repeating: "A", count: 1000)) == nil)
    #expect(DescriptiveTags.genreName("(13)") == nil)
    #expect(DescriptiveTags.genreName("Hi\nWorld") == nil)
    for raw in ["2020", "2020-09", "2020-02-29", "2020-09-03T18:00:00Z", "2020-02-29T23:59:49.10+07:00"] {
        #expect(DescriptiveTags.year(from: raw) == 2020)
    }
    for bad in [
        "2", "not a year", "2021-02-29", "2020-99", "2020junk", "0000", "2021-02-29T12:00:00Z",
        "2020-01-12T12:00:00Zjunk", "2020-01-12T24:61:00Z",
    ] {
        #expect(DescriptiveTags.year(from: bad) == nil)
    }
    let damaged = Data(#"{"genre":22,"releaseYear":0}"#.utf8)
    #expect(try JSONDecoder().decode(DescriptiveTags.self, from: damaged) == DescriptiveTags())
}

@Test func cancelledQueryDoesNotPublishPartialOrUnfilteredResults() async {
    let tracks = [sample("A")]
    let cancelled = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try TrackQuery(sort: .collection).playbackScopes(in: tracks)
    }
    do {
        _ = try await cancelled.value
        Issue.record("A canceled query returned results")
    } catch { #expect(error is CancellationError) }
}

@Test func recentSearchesRetainOnlyBoundedExplicitPublicSubmissions() {
    var searches = RecentTrackSearches()
    searches.submit("  Đường về  ", privateListening: false)
    searches.submit("ĐƯỜNG VỀ", privateListening: false)
    #expect(searches.terms == ["ĐƯỜNG VỀ"])
    searches.submit("private song", privateListening: true)
    searches.submit("   ", privateListening: false)
    searches.submit(String(repeating: "x", count: TrackQuery.maximumSearchBytes + 1), privateListening: false)
    #expect(searches.terms == ["ĐƯỜNG VỀ"])
    for i in 0..<12 { searches.submit("Song \(i)", privateListening: false) }
    #expect(searches.terms == (4..<12).reversed().map { "Song \($0)" })
    searches.clear()
    #expect(searches.terms.isEmpty)
}

@Test func overridesChangeSearchAndGroupingWithoutChangingImportedIdentity() throws {
    let original = sample("Before", genre: "Jazz", year: 2020)
    var catalog = LibraryCatalog()
    try catalog.insert(original)
    try catalog.setMetadataOverrides(
        MetadataValues([.title: "After", .artist: "Edited artist", .genre: "Rock", .releaseYear: "2024"]),
        for: original.id)
    catalog.applyCredits([original.id: try MetadataValues([.composer: "First composer", .bpm: "115.5"])])
    catalog.applyCredits([original.id: try MetadataValues([.composer: "Other", .producer: "New producer"])])
    catalog.applyDescriptiveTags([original.id: DescriptiveTags(genre: "Other", releaseYear: 2022)])
    let edited = try #require(catalog.tracks.first)
    #expect(edited.importedTitle == "Before" && edited.title == "After")
    #expect(edited.artist == "Edited artist" && edited.genre == "Rock" && edited.releaseYear == 2024)
    #expect(edited.metadataValue(for: .composer) == "First composer")
    #expect(edited.metadataValue(for: .producer) == "New producer")
    #expect(edited.metadataValue(for: .bpm) == "115.5")
    #expect(
        edited.id == original.id && edited.fileName == original.fileName && edited.contentHash == original.contentHash)
    #expect(try TrackQuery(text: "After").results(in: catalog.tracks) == [edited])
    var queue = PlaybackQueue()
    queue.startCollection([original, original], shuffled: false)
    queue.selectEntry(queue.entries[1].id)
    let ids = queue.entries.map(\.id)
    let selection = queue.currentEntryID
    queue.reconcile(with: catalog.tracks)
    #expect(queue.entries.map(\.id) == ids && queue.currentEntryID == selection && queue.current == edited)
    #expect(try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(edited)) == edited)
    try catalog.setMetadataOverrides(nil, for: original.id)
    let reset = try #require(catalog.tracks.first)
    #expect(reset.title == "Before" && reset.genre == "Jazz" && reset.releaseYear == 2020)
    #expect(reset.metadataValue(for: .composer) == "First composer")
}

@Test func metadataRejectsUnboundedOrInvalidValuesAndUnknownWireKeys() throws {
    for (field, raw): (MetadataField, String) in [
        (.title, " "), (.producer, "Line\nBreak"), (.composer, String(repeating: "a", count: 4097)),
        (.bpm, "NaN"), (.bpm, "1001"), (.bpm, "1e2"), (.releaseYear, "2020-01"), (.genre, "(56)"),
    ] {
        #expect(throws: CatalogError.invalidMetadata) { try MetadataValues([field: raw]) }
    }
    let raw = Data(#"{"id":"unsafe"}"#.utf8)
    #expect(throws: CatalogError.invalidMetadata) { try JSONDecoder().decode(MetadataValues.self, from: raw) }
}
