import Foundation
import Testing

@testable import PlayerCore

@Test func storageCopiesOriginalBytesAtomicallyWritesIndexAndDeletesOnlyOwnedCopies() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let store = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let source = tmp.appendingPathComponent("input.wav")
    let bytes = Data([0, 0, 0, 0])
    try bytes.write(to: source)
    let song = catalogTrack()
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

@Test func aReplacedManagedFileCannotReadOrDeleteASymlinkTarget() throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let files = try LibraryStorage(at: tmp.appendingPathComponent("Library"))
    let song = catalogTrack()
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
    let image = files.artworkURL(for: catalogTrack().id)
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

@Test func legacyByteMatchesKeepAllSurvivingIdentitiesAfterConcurrentRemoval() async throws {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let storage = try LibraryStorage(at: temporary)
    let first = catalogTrack("Legacy first")
    let second = catalogTrack("Legacy second")
    let different = catalogTrack("Different content")
    let modern = catalogTrack("Has hash", hash: String(repeating: "a", count: 64))
    let candidate = catalogTrack("New import", hash: String(repeating: "b", count: 64))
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
