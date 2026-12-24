import Foundation

/// The full queue and periodic position are independent atomic files. A successful
/// queue commit rotates the generation, invalidating an older position automatically.
public struct PlaybackCheckpointStore: Sendable {
    private let snapshot: URL
    private let progress: URL

    public init(directory: URL) {
        snapshot = directory.appendingPathComponent("playback.json")
        progress = directory.appendingPathComponent("playback-position.json")
    }

    public func restore(using tracks: [Track]) throws
        -> (queue: PlaybackQueue, position: Double, generation: UUID?, requiresSnapshot: Bool)?
    {
        let decoder = JSONDecoder()
        let bytes: Data
        do {
            let values = try snapshot.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else {
                throw CocoaError(.fileReadCorruptFile)
            }
            bytes = try Data(contentsOf: snapshot)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        // Another version's snapshot is left for that version, whatever else it contains.
        if let declared = try? decoder.decode(SnapshotVersion.self, from: bytes),
            declared.version != PlaybackBookmark.currentVersion
        {
            throw CatalogError.unknownVersion
        }
        // Readable bytes of this version that fail to decode or validate are damaged, not unreadable:
        // start empty and let the next queue change replace them.
        do {
            let bookmark = try decoder.decode(PlaybackBookmark.self, from: bytes)
            let saved = try bookmark.restore(using: tracks, progress: readProgress(using: decoder))
            return (saved.queue, saved.position, bookmark.generation, saved.requiresSnapshot)
        } catch is DecodingError {
            return nil
        } catch let error as CocoaError where error.code == .fileReadCorruptFile {
            return nil
        }
    }

    private func readProgress(using decoder: JSONDecoder) -> PlaybackProgress? {
        guard
            let values = try? progress.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let bytes = values.fileSize, (1...1024).contains(bytes),
            let data = try? Data(contentsOf: progress)
        else { return nil }
        return try? decoder.decode(PlaybackProgress.self, from: data)
    }

    public func saveQueue(_ queue: PlaybackQueue, position: Double) throws -> UUID {
        let generation = UUID()
        let bookmark = PlaybackBookmark(queue: queue, position: position, generation: generation)
        try JSONEncoder().encode(bookmark).write(to: snapshot, options: .atomic)
        return generation
    }

    public func savePosition(generation: UUID, entryID: UUID, position: Double) throws {
        let checkpoint = PlaybackProgress(generation: generation, entryID: entryID, seconds: position)
        try JSONEncoder().encode(checkpoint).write(to: progress, options: .atomic)
    }
}

/// Read before the rest of a snapshot, so another version is recognized even when its body
/// cannot be decoded here.
private struct SnapshotVersion: Decodable {
    let version: Int
}
