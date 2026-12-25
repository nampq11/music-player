import Foundation
import Testing

@testable import PlayerCore

private func fingerprint(_ hex: String) -> PlaylistInterchange.Fingerprint {
    .init(sha256: String(repeating: hex, count: 64), byteCount: 4)
}

@Test func m3uReadsOrderRepeatedEntriesAndOnlySafeRelativeReferences() throws {
    let playlist = try PlaylistInterchange(
        m3u: Data(
            """
            #EXTM3U
            #EXTINF:5,Artist - First
            Album/First.wav
            # comment
            ./Album\\First.wav
            https://example.invalid/music.mp3
            ../outside.wav
            C:\\Music\\Song.wav
            /private/absolute.wav
            picture.jpg
            Other Song.m4a
            """.utf8), name: " Road trip ", allowLegacyEncoding: false)
    #expect(playlist.name == "Road trip")
    #expect(
        playlist.entries.map(\.relativePath) == [
            "Album/First.wav", "Album/First.wav", nil, nil, nil, nil, nil, "Other Song.m4a",
        ])
    #expect(playlist.entries[0].label == "Artist - First")
    #expect(playlist.entries[1].label == "First.wav")
    #expect(Set(playlist.entries.map(\.id)).count == 8)
    #expect(throws: PlaylistInterchangeError.invalid) {
        _ = try PlaylistInterchange(
            m3u: Data("#EXTM3U\n#EXT-X-STREAM-INF:NAME=X\nmedia.mp3".utf8), name: "HLS", allowLegacyEncoding: false)
    }
}

@Test func m3uAcceptsBOMAndRejectsInvalidEncodingAndUnboundedInput() throws {
    let data = try #require("#EXTM3U\nCafé.wav\n".data(using: .utf16))
    let parsed = try PlaylistInterchange(m3u: data, name: "Unicode", allowLegacyEncoding: false)
    #expect(parsed.entries.first?.relativePath == "Café.wav")
    let legacy = Data([67, 97, 102, 233, 46, 119, 97, 118])
    #expect(
        try PlaylistInterchange(m3u: legacy, name: "Legacy", allowLegacyEncoding: true)
            .entries.first?.relativePath == "Café.wav")
    #expect(throws: PlaylistInterchangeError.invalid) {
        _ = try PlaylistInterchange(m3u: Data([0xFF, 0x41]), name: "Bad UTF8", allowLegacyEncoding: false)
    }
    #expect(throws: PlaylistInterchangeError.tooLarge) {
        _ = try PlaylistInterchange(
            m3u: Data(String(repeating: "Song.wav\n", count: PlaylistInterchange.maxEntries + 1).utf8),
            name: "Huge", allowLegacyEncoding: false)
    }
    #expect(throws: PlaylistInterchangeError.tooLarge) {
        _ = try PlaylistInterchange(
            m3u: Data(repeating: 0x41, count: PlaylistInterchange.maxBytes + 1), name: "Size",
            allowLegacyEncoding: false)
    }
}

@Test func playlistReferencesDoNotInferIdentityFromMetadataOrReadRemotePaths() throws {
    let a = catalogTrack("Song", hash: fingerprint("a").sha256)
    let b = catalogTrack("Song", hash: fingerprint("b").sha256)
    let sameBytes = catalogTrack("Song legacy")
    let document = try PlaylistInterchange(
        m3u: Data(
            "#EXTINF:5,Song\nAlbum/Song.wav\n\(a.fileName)\n\(a.fileName)\nhttps://example.invalid/song.wav".utf8),
        name: "Source", allowLegacyEncoding: false)
    #expect(
        document.matches(tracks: [a, b], fingerprints: [:]) == [
            .missing, .matched(a.id), .matched(a.id), .unsupported,
        ])
    let fingerprints = [a.id: fingerprint("a"), b.id: fingerprint("b"), sameBytes.id: fingerprint("a")]
    #expect(
        document.matches(
            tracks: [a, b, sameBytes], fingerprints: fingerprints,
            folderFingerprints: [Data("Album/Song.wav".utf8): fingerprint("a")]) == [
                .ambiguous, .missing, .missing, .unsupported,
            ])
    #expect(
        document.matches(
            tracks: [a, b], fingerprints: fingerprints,
            folderFingerprints: [Data("Album/Song.wav".utf8): fingerprint("a")]) == [
                .matched(a.id), .missing, .missing, .unsupported,
            ])
}

@Test func pathlessManifestRemapsVerifiedContentAndPreservesRepeatedOrder() throws {
    let a = catalogTrack("A", hash: fingerprint("a").sha256)
    let b = catalogTrack("B", hash: fingerprint("b").sha256)
    var catalog = LibraryCatalog()
    try catalog.insert(a)
    try catalog.insert(b)
    let source = try catalog.createPlaylist(named: "Road", adding: [a.id, b.id, a.id], duplicates: .addAnyway)
    let playlist = try #require(catalog.playlists.first { $0.id == source })
    let bytes = try PlaylistInterchange.encodeManifest(
        playlist: playlist, tracks: catalog.tracks, fingerprints: [a.id: fingerprint("a"), b.id: fingerprint("b")])
    let text = try #require(String(data: bytes, encoding: .utf8))
    #expect(!text.contains(a.fileName))
    let parsed = try PlaylistInterchange(manifest: bytes)
    #expect(parsed.name == "Road" && parsed.entries.count == 3)
    #expect(parsed.entries.allSatisfy { $0.relativePath == nil })
    let reimported = catalogTrack("Renamed", hash: fingerprint("a").sha256)
    let matches = parsed.matches(
        tracks: [reimported, b], fingerprints: [reimported.id: fingerprint("a"), b.id: fingerprint("b")])
    #expect(matches == [.matched(reimported.id), .matched(b.id), .matched(reimported.id)])
    var fresh = LibraryCatalog()
    try fresh.insert(reimported)
    try fresh.insert(b)
    try fresh.createPlaylist(named: parsed.name, adding: matches.compactMap(\.trackID), duplicates: .addAnyway)
    #expect(fresh.playlists[0].trackIDs == [reimported.id, b.id, reimported.id])
    #expect(Set(fresh.playlists[0].entries.map(\.id)).count == 3)
    #expect(
        parsed.matches(tracks: [a, b], fingerprints: [a.id: fingerprint("b"), b.id: fingerprint("b")])
            == [.ambiguous, .matched(b.id), .ambiguous])
}

@Test func malformedManifestDoesNotAcceptUnknownVersionOrDuplicateOccurrence() throws {
    let song = catalogTrack(hash: fingerprint("a").sha256)
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    try catalog.createPlaylist(named: "Road", adding: [song.id, song.id], duplicates: .addAnyway)
    let bytes = try PlaylistInterchange.encodeManifest(
        playlist: catalog.playlists[0], tracks: [song], fingerprints: [song.id: fingerprint("a")])
    var json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    json["version"] = 99
    #expect(throws: PlaylistInterchangeError.invalid) {
        _ = try PlaylistInterchange(manifest: JSONSerialization.data(withJSONObject: json))
    }
    json["version"] = 1
    var entries = try #require(json["entries"] as? [[String: Any]])
    entries[1]["occurrenceID"] = entries[0]["occurrenceID"]
    json["entries"] = entries
    #expect(throws: PlaylistInterchangeError.invalid) {
        _ = try PlaylistInterchange(manifest: JSONSerialization.data(withJSONObject: json))
    }
}

@Test func m3uExportUsesRelativeMediaLayoutAndNeverOverwritesAnExistingFile() throws {
    let paths = ["Album/Song.wav", "Another.m4a", "Album/Song.wav"]
    let bytes = try PlaylistInterchange.encodeM3U(paths: paths)
    let imported = try PlaylistInterchange(m3u: bytes, name: "Copy", allowLegacyEncoding: false)
    #expect(imported.entries.compactMap(\.relativePath) == paths)
    for unsafe in ["../escape.wav", "https://example.invalid/a.mp3", "/absolute.wav", "C:/song.wav", "a\nother.wav"] {
        #expect(throws: PlaylistInterchangeError.invalid) { _ = try PlaylistInterchange.encodeM3U(paths: [unsafe]) }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try PlaylistInterchange.writeM3U(paths: paths, named: "Road", in: root)
    #expect(try Data(contentsOf: url) == bytes)
    #expect(throws: PlaylistInterchangeError.destinationExists) {
        _ = try PlaylistInterchange.writeM3U(paths: ["Other.wav"], named: "Road", in: root)
    }
    #expect(try Data(contentsOf: url) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [url.lastPathComponent])
}

@Test func cancelledM3UExportDoesNotPublishOrLeakAStagedFile() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let work = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        _ = try PlaylistInterchange.writeM3U(paths: ["Track.wav"], named: "Cancelled", in: root)
    }
    await #expect(throws: CancellationError.self) { try await work.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test func playlistPathMatchingIsByteExactAndPreservesFilenameSpaces() throws {
    let a = catalogTrack("A", hash: fingerprint("a").sha256)
    let b = catalogTrack("B", hash: fingerprint("b").sha256)
    let composed = "Caf\u{00E9}.wav"
    let decomposed = "Cafe\u{0301}.wav"
    let paths = [composed, decomposed, " Song.wav "]
    // The trailing space is part of a filename extension, which is not a supported media extension.
    let text = Data(("#EXTM3U\n" + paths.joined(separator: "\n")).utf8)
    let document = try PlaylistInterchange(m3u: text, name: "Unicode paths", allowLegacyEncoding: false)
    #expect(Data(try #require(document.entries[0].relativePath).utf8) == Data(composed.utf8))
    #expect(Data(try #require(document.entries[1].relativePath).utf8) == Data(decomposed.utf8))
    #expect(document.entries[2].relativePath == nil)
    #expect(
        document.matches(
            tracks: [a, b], fingerprints: [a.id: fingerprint("a"), b.id: fingerprint("b")],
            folderFingerprints: [Data(composed.utf8): fingerprint("a"), Data(decomposed.utf8): fingerprint("b")])
            == [.matched(a.id), .matched(b.id), .unsupported])
}

@Test func m3uExportRejectsAnOversizedOutputBeforeJoiningReferences() throws {
    let path = String(repeating: "a", count: 4090) + ".wav"
    #expect(throws: PlaylistInterchangeError.tooLarge) {
        _ = try PlaylistInterchange.encodeM3U(paths: Array(repeating: path, count: 1100))
    }
}
