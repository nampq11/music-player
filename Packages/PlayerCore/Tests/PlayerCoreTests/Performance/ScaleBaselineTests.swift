import Foundation
import PlayerCore
import Testing

/// CI runs one small correctness pass. A release run with FERMATA_BENCHMARK_TRACKS=1000 or 10000 also reports timings.
@Test func metadataScaleBaseline() throws {
    let count = try #require(Int(ProcessInfo.processInfo.environment["FERMATA_BENCHMARK_TRACKS"] ?? "100"))
    try #require([100, 1_000, 10_000].contains(count))
    let reportTimings = count > 100
    let albumCount = count / 10
    let tracks = try (0..<count).map { index -> Track in
        let id = try #require(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", index)))
        let album = index % albumCount
        let trackNumber = 10 - index / albumCount
        return Track(
            id: id, fileName: "\(id).wav", title: "\(index.isMultiple(of: 10) ? "Marker" : "Song") \(index)",
            artist: "Artist \(album % 10)", album: "Album \(album)", duration: 180, format: "WAV",
            byteCount: 15_876_044,
            sampleRate: 44_100, codec: "lpcm", channels: 1, bitDepth: 16,
            albumTags: AlbumTags(track: UInt16(trackNumber)))
    }
    let catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(tracks))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let storage = try LibraryStorage(at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let checkpoints = PlaybackCheckpointStore(directory: root)
    var queue = PlaybackQueue()
    queue.startCollection(tracks, shuffled: true)
    let selected = try #require(queue.currentEntryID)

    func measure<Value>(
        _ name: String, run: () throws -> Value, check: (Value) throws -> Void = { _ in }
    ) throws {
        var samples: [Duration] = []
        for iteration in reportTimings ? -3..<25 : 0..<1 {
            let start = ContinuousClock.now
            let value = try run()
            let elapsed = start.duration(to: .now)
            try check(value)
            if iteration >= 0 { samples.append(elapsed) }
        }
        guard reportTimings else { return }
        samples.sort()
        // Nearest-rank median and p95, not the maximum of a small sample.
        func milliseconds(at percentile: Int) -> Double {
            let components = samples[(percentile * samples.count + 99) / 100 - 1].components
            return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
        }
        print(
            String(format: "%d %@ median_ms=%.3f p95_ms=%.3f", count, name, milliseconds(at: 50), milliseconds(at: 95)))
    }

    try measure(
        "search.ranked", run: { try TrackQuery(text: "marker").results(in: tracks) },
        check: { matches in
            #expect(matches.count == count / 10)
        })
    try measure(
        "search.typo", run: { try TrackQuery(text: "makrer").results(in: tracks) },
        check: { matches in
            #expect(matches.count == count / 10)
        })
    try measure(
        "albums.order", run: { AlbumKey.inPlaybackOrder(tracks) },
        check: { ordered in
            #expect(ordered.count == count)
            #expect(ordered.first?.album == "Album 0")
            #expect(ordered.first?.albumTags?.track == 1)
        })
    try measure("catalog.save", run: { try storage.save(catalog) })
    try measure(
        "catalog.load", run: { try storage.load() },
        check: { loaded in
            #expect(loaded == catalog)
        })

    var generation = UUID()
    try measure("queue.save", run: { generation = try checkpoints.saveQueue(queue, position: 0) })
    let snapshotURL = root.appendingPathComponent("playback.json")
    let snapshot = try Data(contentsOf: snapshotURL)
    try measure(
        "position.save", run: { try checkpoints.savePosition(generation: generation, entryID: selected, position: 42) })
    #expect(try Data(contentsOf: snapshotURL) == snapshot)
    try measure(
        "queue.restore", run: { try checkpoints.restore(using: tracks) },
        check: { restored in
            let restored = try #require(restored)
            #expect(restored.queue.currentEntryID == selected)
            #expect(restored.queue.entries.count == count)
            #expect(restored.queue.isShuffled)
            #expect(restored.position == 42)
        })
    let positionBytes = try Data(contentsOf: root.appendingPathComponent("playback-position.json")).count
    #expect(positionBytes <= 1024)
    if reportTimings {
        let catalogBytes = try storage.index.resourceValues(forKeys: [.fileSizeKey]).fileSize
        print("\(count) bytes catalog=\(try #require(catalogBytes)) queue=\(snapshot.count) position=\(positionBytes)")
    }
}
