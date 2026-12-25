import Foundation
import Testing

@testable import PlayerCore

// Portable checks use a stand-in checksum. The Apple-native smoke exercises CryptoKit SHA-256 and real file reads.
private let backupChecksum = String(repeating: "c", count: 64)

private func recordedDigest(_ track: Track) -> LibraryBackup.Fingerprint? {
    track.contentHash.map { ($0, track.byteCount) }
}

@Test func backupRoundTripRemapsReimportsAndCommitsOnlyTheConfirmedOrganization() throws {
    let a = catalogTrack("First", hash: String(repeating: "a", count: 64))
    let b = catalogTrack("Second", hash: String(repeating: "b", count: 64))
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
    let newA = catalogTrack("Different title after reimport", hash: a.contentHash)
    let newB = catalogTrack("Reimported second", hash: b.contentHash)
    let other = catalogTrack("Only on this device", hash: String(repeating: "d", count: 64))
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
    let song = catalogTrack(hash: String(repeating: "a", count: 64))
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
    for version in [0, 5] {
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
    let legacy = catalogTrack("Old import")
    try source.insert(legacy)
    let digest = String(repeating: "1", count: 64)
    #expect(throws: BackupError.unreadableOriginal) {
        try LibraryBackup(catalog: source, songOrder: .title) { _ in nil }
    }
    let backup = try LibraryBackup(catalog: source, songOrder: .title) { _ in (digest, legacy.byteCount) }
    var local = LibraryCatalog()
    let wrongBytes = catalogTrack("Old import", hash: String(repeating: "2", count: 64))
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
    try duplicates.insert(catalogTrack("Spelling one"))
    try duplicates.insert(catalogTrack("Spelling two"))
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
    #expect(try Data(contentsOf: held.appendingPathComponent(storage.index.lastPathComponent)) == before)
}

@Test func backupPreservesLegacyDuplicateIdentitiesWithoutGuessingAfterReimport() throws {
    // The original array-only catalog allowed distinct song IDs for identical bytes.
    let first = catalogTrack("Legacy first")
    let second = catalogTrack("Legacy second")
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
    try storage.save(source)
    let preserved = try backup.preview(in: source, fingerprint: fingerprint).restore(replacing: source, in: storage)
    #expect(preserved.playlists.first?.trackIDs == [second.id, first.id])
    #expect(preserved.favoriteIDs == [second.id])
    #expect(try storage.load() == preserved)

    // A sole exact reimport cannot safely stand in for both old occurrences.
    let reimport = catalogTrack("Reimport", hash: digest)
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
    try storage.save(partlyPreserved)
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
    let songs = (0..<1_000).map { catalogTrack("Fixture \($0)", hash: String(format: "%064x", $0)) }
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
        try longLabels.insert(catalogTrack(title, hash: String(format: "%064x", index)))
    }
    // All individual labels fit; their aggregate cannot fit in the manifest even before escaping.
    #expect(throws: BackupError.tooLarge) {
        try LibraryBackup(catalog: longLabels, songOrder: .title, fingerprint: recordedDigest)
    }
}

@Test func folderBackupsRoundTripAndV1RestoresExplicitlyReplaceFoldersWithFlatOrganization() throws {
    let song = catalogTrack(hash: String(repeating: "7", count: 64))
    var source = LibraryCatalog()
    try source.insert(song)
    try source.createPlaylist(named: "Travel")
    let playlist = try #require(source.playlists.first?.id)
    try source.addTrack(song.id, to: playlist)
    func backup(_ catalog: LibraryCatalog, version: Int) throws -> LibraryBackup {
        let backup = try LibraryBackup(catalog: catalog, songOrder: .album, fingerprint: recordedDigest)
        let data = try backup.encoded { _ in backupChecksum }
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["version"] as? Int == 4)
        // Build the actual historical wire format, not a v3 manifest with a relabeled envelope.
        let encoded = try #require(json["manifest"] as? String)
        let bytes = try #require(Data(base64Encoded: encoded))
        var manifest = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        if version == 1 { manifest.removeValue(forKey: "folders") }
        // The historical song records did not contain descriptive metadata or overrides.
        manifest["songs"] = (manifest["songs"] as? [[String: Any]])?.map { song in
            song.filter { !["descriptiveTags", "credits", "metadataOverrides"].contains($0.key) }
        }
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
    let newSong = catalogTrack("Reimport", hash: song.contentHash)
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

@Test func strictV3BackupPreservesOccurrencesAcrossReimportAndRejectsAmbiguousShapes() throws {
    let track = catalogTrack(hash: String(repeating: "7", count: 64))
    let newTrack = catalogTrack("Reimported", hash: track.contentHash)
    var source = LibraryCatalog()
    try source.insert(track)
    let list = try source.createPlaylist(named: "Repeated", adding: [track.id, track.id], duplicates: .addAnyway)
    let entries = source.playlists[0].entries
    let backup = try LibraryBackup(catalog: source, songOrder: .title, fingerprint: recordedDigest)
    let encoded = try backup.encoded { _ in backupChecksum }
    var legacyEnvelope = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    legacyEnvelope["version"] = 3
    let decoded = try LibraryBackup(reading: JSONSerialization.data(withJSONObject: legacyEnvelope)) { _ in
        backupChecksum
    }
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

@Test func backupV4RestoresOverridesOnlyToVerifiedMatchesAndPreservesImportedValues() throws {
    let digest = String(repeating: "a", count: 64)
    let original = catalogTrack("Original", hash: digest)
    var source = LibraryCatalog()
    try source.insert(original)
    try source.setMetadataOverrides(
        MetadataValues([.title: "Edited title", .composer: "Correction"]), for: original.id)
    source.applyCredits([original.id: try MetadataValues([.composer: "Imported composer", .label: "Label"])])
    source.applyDescriptiveTags([original.id: DescriptiveTags(genre: "Jazz", releaseYear: 2024)])
    let backup = try LibraryBackup(catalog: source, songOrder: .title, fingerprint: recordedDigest)
    let encoded = try backup.encoded { _ in backupChecksum }
    let decoded = try LibraryBackup(reading: encoded) { _ in backupChecksum }
    let reimport = catalogTrack("Fresh original", hash: digest)
    let unrelated = catalogTrack("Unrelated", hash: String(repeating: "b", count: 64))
    var target = LibraryCatalog()
    try target.insert(reimport)
    try target.insert(unrelated)
    try target.setMetadataOverrides(MetadataValues([.title: "Unrelated edit"]), for: unrelated.id)
    target.applyCredits([reimport.id: try MetadataValues([.composer: "Fresh import composer"])])
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    try storage.save(target)
    let preview = try decoded.preview(in: target, fingerprint: recordedDigest)
    #expect(preview.restoresTrackMetadata)
    let restored = try preview.restore(replacing: target, in: storage)
    let track = try #require(restored.tracks.first)
    #expect(track.id == reimport.id && track.contentHash == digest && track.fileName == reimport.fileName)
    #expect(track.title == "Edited title" && track.importedTitle == "Fresh original")
    #expect(track.metadataValue(for: .composer) == "Correction")
    #expect(track.importedValue(for: .composer) == "Fresh import composer")
    #expect(track.metadataValue(for: .label) == "Label")
    #expect(track.genre == "Jazz" && track.releaseYear == 2024)
    #expect(restored.tracks.last?.title == "Unrelated edit")
    #expect(try storage.load() == restored)

    // A historical backup cannot express overrides and must not reset existing edits.
    var envelope = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let base64 = try #require(envelope["manifest"] as? String)
    let payload = try #require(Data(base64Encoded: base64))
    var manifest = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
    let songs = try #require(manifest["songs"] as? [[String: Any]])
    manifest["songs"] = songs.map {
        $0.filter { !["descriptiveTags", "credits", "metadataOverrides"].contains($0.key) }
    }
    envelope["version"] = 3
    envelope["manifest"] = try JSONSerialization.data(withJSONObject: manifest).base64EncodedString()
    let old = try LibraryBackup(reading: JSONSerialization.data(withJSONObject: envelope)) { _ in backupChecksum }
    let oldPreview = try old.preview(in: restored, fingerprint: recordedDigest)
    #expect(!oldPreview.restoresTrackMetadata)
    #expect(try oldPreview.restore(replacing: restored, in: storage).tracks == restored.tracks)
}

@Test func invalidV4MetadataCannotGrantPathOrIdentityAuthority() throws {
    let id = UUID().uuidString
    let song: [String: Any] = [
        "id": id, "title": "Title", "artist": "Artist", "album": "Album",
        "byteCount": 4, "sha256": String(repeating: "a", count: 64),
    ]
    for fields: [String: Any] in [
        ["metadataOverrides": ["fileName": "../other.wav"]],
        ["metadataOverrides": ["releaseYear": "202x"]],
        ["metadataOverrides": ["bpm": "NaN"]],
        ["credits": ["title": "Not a credit"]],
        ["credits": ["composer": String(repeating: "a", count: 4097)]],
        ["descriptiveTags": ["genre": "Jazz", "path": "/not-owned"]],
        ["descriptiveTags": ["releaseYear": 0]],
    ] {
        let record = song.merging(fields) { _, new in new }
        let manifest: [String: Any] = [
            "songs": [record], "playlists": [], "folders": [], "favorites": [], "songOrder": "Title",
        ]
        let bytes = try JSONSerialization.data(withJSONObject: manifest)
        let envelope: [String: Any] = [
            "version": 4, "sha256": backupChecksum, "manifest": bytes.base64EncodedString(),
        ]
        #expect(throws: BackupError.invalid) {
            try LibraryBackup(reading: JSONSerialization.data(withJSONObject: envelope)) { _ in backupChecksum }
        }
    }
}

@Test func backupMetadataRestoreReanchorsSurvivingArtistPins() throws {
    let a1 = catalogTrack("A1", hash: String(repeating: "a", count: 64), artist: "A")
    let a2 = catalogTrack("A2", hash: String(repeating: "b", count: 64), artist: "A")
    let b = catalogTrack("B", hash: String(repeating: "c", count: 64), artist: "B")
    var target = LibraryCatalog()
    for song in [a1, a2, b] { try target.insert(song) }
    try target.setPinned(true, target: .artist(a1.id))
    try target.setPinned(true, target: .artist(b.id))
    let pins = target.pins.map(\.id)
    var source = target
    try source.setMetadataOverrides(MetadataValues([.artist: "B"]), for: a1.id)
    let backup = try LibraryBackup(catalog: source, songOrder: .title, fingerprint: recordedDigest)
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    try storage.save(target)
    let restored = try backup.preview(in: target, fingerprint: recordedDigest).restore(replacing: target, in: storage)
    #expect(restored.pins.map(\.id) == pins)
    #expect(restored.pins.map(\.target) == [.artist(a2.id), .artist(b.id)])
    #expect(try storage.load() == restored)
}
