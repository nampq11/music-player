import Foundation
import Testing

@testable import PlayerCore

@Test func bookmarkRestoresOccurrencesModesAndPositionAgainstTheCurrentLibrary() throws {
    let a = queueTrack("A")
    let b = queueTrack("B")
    let c = queueTrack("C")
    var original = PlaybackQueue()
    original.replace(with: [a, b, c, b], startingAt: b.id)
    original.toggleShuffle()
    original.cycleRepeatMode()
    let bookmark = PlaybackBookmark(queue: original, position: 17.25)
    let data = try JSONEncoder().encode(bookmark)
    let decoded = try JSONDecoder().decode(PlaybackBookmark.self, from: data)
    let restored = try decoded.restore(using: [c, a, b])
    var queue = restored.queue
    let time = restored.position
    #expect(time == 17.25)
    #expect(queue.entries == original.entries && queue.currentEntryID == original.currentEntryID)
    #expect(queue.isShuffled && queue.repeatMode == .all)
    queue.toggleShuffle()
    #expect(queue.tracks == [a, b, c, b])
    let reduced = try decoded.restore(using: [a, c])
    original.reconcile(with: [a, c])
    #expect(reduced.queue.entries == original.entries && reduced.queue.currentEntryID == original.currentEntryID)
    #expect(reduced.position == 0)
    let oversized = PlaybackBookmark(queue: queue, position: 1_000)
    #expect(try oversized.restore(using: [a, b, c]).position == b.duration)
}

@Test func malformedPlaybackCheckpointsAreRejectedInsteadOfStartingUnexpectedAudio() throws {
    let a = queueTrack("A")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let data = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 0))
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let entries = try #require(json["entries"] as? [[String: Any]])
    for field in [
        ["version": 9], ["selected": UUID().uuidString],
        ["entries": entries + entries], ["originalOrder": []], ["seconds": -1],
    ] as [[String: Any]] {
        let altered = try JSONSerialization.data(withJSONObject: json.merging(field) { _, new in new })
        let invalid = try JSONDecoder().decode(PlaybackBookmark.self, from: altered)
        #expect(throws: (any Error).self) { try invalid.restore(using: [a]) }
    }
}

@Test func repeatedPositionWritesOnlyTouchTheSmallCheckpoint() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let a = queueTrack("A")
    var queue = PlaybackQueue()
    for _ in 0..<10_000 { queue.enqueue(a) }
    let generation = try store.saveQueue(queue, position: 3)
    let entryID = try #require(queue.currentEntryID)
    let snapshotBytes = try Data(contentsOf: snapshot)
    // A sentinel modification time detects any accidental rewrite even with identical bytes.
    let sentinel = Date(timeIntervalSince1970: 1_000_000)
    try FileManager.default.setAttributes([.modificationDate: sentinel], ofItemAtPath: snapshot.path)
    for position in [10.0, 20, 30] {
        try store.savePosition(generation: generation, entryID: entryID, position: position)
    }
    let after = try FileManager.default.attributesOfItem(atPath: snapshot.path)[.modificationDate] as? Date
    #expect(after == sentinel)
    #expect(try Data(contentsOf: snapshot) == snapshotBytes)
    #expect(try Data(contentsOf: progress).count < 200)
    let restored = try #require(try store.restore(using: [a]))
    #expect(restored.position == 30)
    #expect(restored.queue.entries == queue.entries)
    #expect(restored.generation == generation)
    #expect(!restored.requiresSnapshot)
}

@Test func stalePositionCannotOverrideANewSelectionQueueOrRepeatIteration() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let a = queueTrack("A")
    let b = queueTrack("B")
    var queue = PlaybackQueue()
    queue.replace(with: [a, b], startingAt: a.id)
    queue.cycleRepeatMode()
    queue.cycleRepeatMode()
    let oldGeneration = try store.saveQueue(queue, position: 4)
    let current = try #require(queue.currentEntryID)
    try store.savePosition(generation: oldGeneration, entryID: current, position: 42)
    #expect(try store.restore(using: [a, b])?.position == 42)

    // Repeat One reloads the same occurrence, yet must not restore old progress.
    _ = queue.advanceAfterEnd()
    #expect(queue.currentEntryID == current)
    let repeatGeneration = try store.saveQueue(queue, position: 0)
    #expect(repeatGeneration != oldGeneration)
    #expect(try store.restore(using: [a, b])?.position == 0)
    try store.savePosition(generation: repeatGeneration, entryID: current, position: 9)
    queue.enqueue(a)
    let changedGeneration = try store.saveQueue(queue, position: 11)
    #expect(try store.restore(using: [a, b])?.position == 11)
    try store.savePosition(generation: changedGeneration, entryID: current, position: 20)
    queue.next()
    let selectedGeneration = try store.saveQueue(queue, position: 1)
    #expect(try store.restore(using: [a, b])?.position == 1)
    // Even a matched generation cannot apply another occurrence's position.
    try store.savePosition(generation: selectedGeneration, entryID: current, position: 20)
    #expect(try store.restore(using: [a, b])?.position == 1)
    let selectedID = try #require(queue.currentEntryID)
    try store.savePosition(generation: selectedGeneration, entryID: selectedID, position: 35)
    let reduced = try #require(try store.restore(using: [a]))
    #expect(reduced.position == 0)
    #expect(reduced.requiresSnapshot)
    #expect(reduced.queue.current?.id == a.id)
}

@Test func legacySnapshotsAndInvalidProgressFallBackWithoutDamagingTheQueue() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let a = queueTrack("A")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let current = try #require(queue.currentEntryID)
    let generation = try store.saveQueue(queue, position: 5)
    for position in [-1.0, 61] {
        try store.savePosition(generation: generation, entryID: current, position: position)
        #expect(try store.restore(using: [a])?.position == 5)
    }
    try Data("broken".utf8).write(to: progress)
    #expect(try store.restore(using: [a])?.position == 5)
    // A prior v1 bookmark without a generation remains readable.
    var old = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: snapshot)) as? [String: Any])
    old.removeValue(forKey: "generation")
    try JSONSerialization.data(withJSONObject: old).write(to: snapshot)
    try store.savePosition(generation: generation, entryID: current, position: 42)
    let restored = try #require(try store.restore(using: [a]))
    #expect(restored.position == 5 && restored.generation == nil && restored.requiresSnapshot)
    #expect(restored.queue.entries == queue.entries)
}

@Test func damagedSnapshotsStartEmptyAndAreReplacedWhileUnknownVersionsAreRefused() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let a = queueTrack("A")
    let b = queueTrack("B")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    _ = try store.saveQueue(queue, position: 5)
    let saved = try Data(contentsOf: snapshot)
    let json = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
    func altered(_ field: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: json.merging(field) { _, new in new })
    }
    // Damaged bytes of this version carry nothing to protect: one bad byte must not disable
    // checkpointing on this or any later launch.
    let dangling = try altered(["selected": UUID().uuidString])
    for damaged in [Data(saved.prefix(12)), Data("broken".utf8), dangling] {
        try damaged.write(to: snapshot)
        #expect(try store.restore(using: [a]) == nil)
        var replacement = PlaybackQueue()
        replacement.enqueue(b)
        let generation = try store.saveQueue(replacement, position: 0)
        let restored = try #require(try store.restore(using: [a, b]))
        #expect(restored.queue.entries == replacement.entries && restored.generation == generation)
    }

    // A snapshot written by another version is refused and left for that version,
    // including a body this version cannot decode.
    let unfamiliar = try altered(["version": 9, "seconds": "later"])
    for other in [try altered(["version": 9]), unfamiliar] {
        try other.write(to: snapshot)
        #expect(throws: CatalogError.unknownVersion) { try store.restore(using: [a]) }
        #expect(try Data(contentsOf: snapshot) == other)
    }
}

@Test func checkpointsRequireRegularFilesAndBoundOptionalProgress() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let external = directory.appendingPathComponent("external.json")
    let a = queueTrack("A")
    #expect(try store.restore(using: [a]) == nil)
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let generation = try store.saveQueue(queue, position: 5)
    let current = try #require(queue.currentEntryID)
    try store.savePosition(generation: generation, entryID: current, position: 42)
    let valid = try Data(contentsOf: progress)
    try (valid + Data(repeating: 32, count: 1024)).write(to: progress)
    #expect(try store.restore(using: [a])?.position == 5)

    try valid.write(to: external)
    try files.removeItem(at: progress)
    try files.createSymbolicLink(at: progress, withDestinationURL: external)
    #expect(try store.restore(using: [a])?.position == 5)
    #expect(try Data(contentsOf: external) == valid)
    try files.removeItem(at: progress)
    try files.createDirectory(at: progress, withIntermediateDirectories: false)
    #expect(try store.restore(using: [a])?.position == 5)

    // A failed or unsafe structural checkpoint cannot be treated as an empty library.
    try files.removeItem(at: progress)
    try files.moveItem(at: snapshot, to: directory.appendingPathComponent("backup.json"))
    try files.createSymbolicLink(at: snapshot, withDestinationURL: directory.appendingPathComponent("backup.json"))
    #expect(throws: (any Error).self) { try store.restore(using: [a]) }
    try files.removeItem(at: snapshot)
    try files.createDirectory(at: snapshot, withIntermediateDirectories: false)
    try valid.write(to: progress)
    #expect(throws: (any Error).self) { try store.saveQueue(queue, position: 0) }
    #expect(try Data(contentsOf: progress) == valid)
}
