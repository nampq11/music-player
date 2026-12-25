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

/// Storage experiment: metadata-only synthetic data; opt-in, with no latency gate.
@Test func catalogPersistenceBenchmark() throws {
    guard let raw = ProcessInfo.processInfo.environment["FERMATA_STORAGE_BENCHMARK_TRACKS"] else { return }
    let count = try #require(Int(raw))
    try #require([1_000, 10_000, 50_000].contains(count))
    func track(_ index: Int) throws -> Track {
        let id = try #require(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", index)))
        return Track(
            id: id, fileName: "\(id).wav", title: "\(index.isMultiple(of: 10) ? "Marker" : "Song") \(index)",
            artist: "Artist \(index % 100)", album: "Album \(index / 10)", duration: 180, format: "WAV",
            byteCount: 15_876_044, sampleRate: 44_100, codec: "lpcm", channels: 1, bitDepth: 16,
            contentHash: String(format: "%064x", index + 1))
    }
    let tracks = try (0..<count).map(track)
    var baseline = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(tracks))
    let list = try baseline.createPlaylist(
        named: "Benchmark list", adding: tracks.prefix(1_000).map(\.id), duplicates: .addAnyway)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = try LibraryStorage(at: root)
    defer { try? FileManager.default.removeItem(at: root) }

    try store.save(baseline)
    func measure(_ name: String, samples: Int = 7, prepare: () throws -> Void = {}, _ operation: () throws -> Void)
        throws
    {
        var observed: [Double] = []
        for iteration in -1..<samples {
            try prepare()
            let start = ContinuousClock.now
            try operation()
            let parts = start.duration(to: .now).components
            if iteration >= 0 { observed.append(Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15) }
        }
        observed.sort()
        print(
            String(
                format: "%d %@ median_ms=%.3f max_ms=%.3f", count, name,
                observed[observed.count / 2], observed[observed.count - 1]))
    }

    let last = try #require(tracks.last)
    try measure("catalog.save") { try store.save(baseline, replacing: baseline) }
    try measure("catalog.load") {
        let loaded = try store.load()
        #expect(loaded == baseline)
    }
    try measure("library.lookup.100") {
        for index in 0..<100 {
            let track = tracks[index * count / 100]
            #expect(baseline.tracks.first(where: { $0.id == track.id })?.id == track.id)
        }
    }
    try measure("search.ranked") {
        let results = try TrackQuery(text: "marker").results(in: tracks)
        #expect(results.count == count / 10)
    }
    try measure("favorite.write") {
        var updated = baseline
        try updated.toggleFavorite(last.id)
        try store.save(updated, replacing: baseline)
        baseline = updated
    }
    try measure("playlist.append.write") {
        var updated = baseline
        try updated.addTracks([last.id, last.id], to: list, duplicates: .addAnyway)
        try store.save(updated, replacing: baseline)
        baseline = updated
    }
    // Import commits each accepted record in today's app; time a bounded batch without audio I/O.
    try measure(
        "bulk.5.per_track_commits", samples: 3, prepare: { try store.save(baseline) },
        {
            var updated = baseline
            for index in 0..<5 {
                let next = try track(count + index)
                let previous = updated
                try updated.insert(next)
                try store.save(updated, replacing: previous)
            }
        })
    try store.save(baseline)
    #expect(try store.load() == baseline)
    let bytes = try #require(try store.index.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    print("\(count) catalog_bytes=\(bytes)")
    #if os(Linux)
        if let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
            let peak = status.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("VmHWM:") })
        {
            print("\(count) process_peak \(peak)")
        }
    #endif
}

/// Explicit opt-in synthetic-file metadata check, not an iPhone or real-codec benchmark.
@Test func libraryAuditScaleBaseline() async throws {
    guard let raw = ProcessInfo.processInfo.environment["FERMATA_AUDIT_BENCHMARK_TRACKS"] else { return }
    let count = try #require(Int(raw))
    try #require([1_000, 10_000].contains(count))
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LibraryStorage(at: root)
    let fixture = Data([0, 0, 0, 0])
    let tracks = try (0..<count).map { index in
        let id = try #require(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", index)))
        let track = Track(
            id: id, fileName: "\(id).wav", title: "Synthetic \(index)", artist: "Fixture", album: "Audit",
            duration: 1, format: "WAV", byteCount: Int64(fixture.count),
            contentHash: String(format: "%064x", index + 1))
        try fixture.write(to: #require(store.audioURL(for: track)))
        return track
    }
    let catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(tracks))
    try store.save(catalog)
    var timings: [Double] = []
    for i in -1..<5 {
        let start = ContinuousClock.now
        let report = try await store.audit(tracks: tracks)
        let elapsed = start.duration(to: .now).components
        #expect(report.songs.count == count && report.songs.allSatisfy { $0.status == .sizeMatched })
        #expect(report.unindexed.isEmpty && !report.verifiedContent)
        if i >= 0 { timings.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15) }
    }
    timings.sort()
    print(String(format: "Audit metadata-only %d tracks median_ms=%.3f", count, timings[2]))
}
