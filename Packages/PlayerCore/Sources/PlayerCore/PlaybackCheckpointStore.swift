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
        -> (queue: PlaybackQueue, position: Double, generation: UUID?, requiresSnapshot: Bool)? {
        let decoder = JSONDecoder()
        let bookmark: PlaybackBookmark
        do {
            let values = try snapshot.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else {
                throw CocoaError(.fileReadCorruptFile)
            }
            bookmark = try decoder.decode(PlaybackBookmark.self, from: Data(contentsOf: snapshot))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
        let savedProgress = readProgress(using: decoder)
        let saved = try bookmark.restore(using: tracks, progress: savedProgress)
        return (saved.queue, saved.position, bookmark.generation, saved.requiresSnapshot)
    }

    private func readProgress(using decoder: JSONDecoder) -> PlaybackProgress? {
        guard let values = try? progress.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize, (1...1024).contains(bytes),
              let data = try? Data(contentsOf: progress) else { return nil }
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
