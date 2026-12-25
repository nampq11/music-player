import Foundation
import Observation
import PlayerCore

@MainActor
@Observable
final class LibraryStore {
    private var catalog = LibraryCatalog()
    private let storage: LibraryStorage?
    private(set) var isImporting = false
    private(set) var isRefreshingAlbumTags = false
    private(set) var isRefreshingReplayGain = false
    var errorMessage: String?

    /// Playback checkpoints are stored in the library's container, beside its index.
    var checkpointDirectory: URL? { storage?.root }
    var tracks: [Track] { catalog.tracks }
    var playlists: [Playlist] { catalog.playlists }
    var favoriteIDs: Set<UUID> { catalog.favoriteIDs }
    var history: [PlayEvent] { catalog.history }
    var recentlyPlayed: [Track] { catalog.recentlyPlayed }

    init() {
        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true)
            let files = try LibraryStorage(at: support.appendingPathComponent("MusicPlayer", isDirectory: true))
            let restored = try files.load()
            storage = files
            catalog = restored
        } catch {
            storage = nil
            errorMessage = "Unable to open the library. No files were changed. \(error.localizedDescription)"
        }
    }

    func fileURL(for track: Track) -> URL? {
        guard let stored = tracks.first(where: { $0.id == track.id }),
            let url = storage?.readableAudioURL(for: stored)
        else { return nil }
        return url
    }

    func songs(in playlists: [Playlist]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return playlists.flatMap { playlist in playlist.trackIDs.compactMap { byID[$0] } }
    }

    func artworkURL(for track: Track) -> URL? {
        guard track.artworkAvailable == true else { return nil }
        return storage?.artworkURL(for: track.id)
    }

    func importFiles(_ urls: [URL]) async {
        guard !isImporting else { return }
        guard let storage else {
            errorMessage = "Library storage is unavailable."
            return
        }
        isImporting = true
        defer { isImporting = false }
        var failures: [String] = []
        for source in urls {
            do {
                try Task.checkCancellation()
                let candidate = try await AudioImport.prepare(source, storage: storage)
                do {
                    // Earlier app versions have no digest. Compare only same-size legacy files off the UI actor.
                    let legacy = tracks.filter { $0.contentHash == nil && $0.byteCount == candidate.byteCount }
                    let duplicate = await Task.detached(priority: .utility) {
                        guard let file = storage.audioURL(for: candidate) else { return nil as UUID? }
                        return legacy.first { track in
                            guard let old = storage.readableAudioURL(for: track) else { return false }
                            return FileManager.default.contentsEqual(atPath: old.path, andPath: file.path)
                        }?.id
                    }.value
                    if let duplicate, tracks.contains(where: { $0.id == duplicate }) {
                        throw CatalogError.duplicateTrack
                    }
                    try Task.checkCancellation()
                    try commit { try $0.insert(candidate) }
                } catch {
                    try? storage.discard(candidate)
                    throw error
                }
            } catch is CancellationError {
                break
            } catch {
                failures.append("\(source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    func refreshAlbumTags() async {
        guard !isRefreshingAlbumTags, let storage else { return }
        let missing = tracks.filter { $0.albumTags == nil }
        guard !missing.isEmpty else { return }
        isRefreshingAlbumTags = true
        defer { isRefreshingAlbumTags = false }
        do {
            let updates = try await AudioImport.refreshAlbumTags(for: missing, storage: storage)
            try Task.checkCancellation()
            if !updates.isEmpty { try commit { $0.applyAlbumTags(updates) } }
            if updates.count < missing.count {
                errorMessage = "Some stored files could not be read. Their album details can be refreshed later."
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func lyrics(for id: UUID) async -> LocalLyrics {
        guard let storage, let track = tracks.first(where: { $0.id == id }) else { return .unavailable }
        return await LocalLyrics.load(for: track, from: storage)
    }

    func importLyrics(_ source: URL, for id: UUID) async throws {
        guard let storage else { throw CatalogError.invalidIndex }
        let document = try await LocalLyrics.readSelection(source)
        try Task.checkCancellation()
        // Files may stay open while the queue changes or the selected song is deleted.
        guard tracks.contains(where: { $0.id == id }) else { throw CatalogError.notFound }
        try storage.saveLyrics(document, for: id)
    }

    func removeImportedLyrics(for id: UUID) throws {
        guard let storage, tracks.contains(where: { $0.id == id }) else { throw CatalogError.notFound }
        try storage.removeLyrics(for: id)
    }

    func refreshReplayGainTags() async {
        guard !isRefreshingReplayGain, let storage else { return }
        let missing = tracks.filter { $0.replayGain == nil }
        guard !missing.isEmpty else { return }
        isRefreshingReplayGain = true
        defer { isRefreshingReplayGain = false }
        do {
            let updates = try await Self.scanReplayGain(missing, storage: storage)
            try Task.checkCancellation()
            if !updates.isEmpty { try commit { $0.applyReplayGainTags(updates) } }
            if updates.count < missing.count {
                errorMessage = "Some stored files could not be read. Their ReplayGain tags can be refreshed later."
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @concurrent
    private static func scanReplayGain(_ tracks: [Track], storage: LibraryStorage) async throws -> [UUID:
        ReplayGainTags]
    {
        var updates: [UUID: ReplayGainTags] = [:]
        for track in tracks {
            try Task.checkCancellation()
            guard let url = storage.readableAudioURL(for: track) else { continue }
            updates[track.id] = try? ReplayGainTags.read(from: url)
        }
        return updates
    }

    func removeTrack(_ trackID: UUID) {
        guard let track = tracks.first(where: { $0.id == trackID }), let storage else { return }
        do {
            try commit { try $0.remove(trackID) }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        // Commit references before unlinking: a failed write must never break an existing track.
        do { try storage.discard(track) } catch {
            errorMessage = "Removed from the library, but its stored copy could not be fully deleted."
        }
    }

    func toggleFavorite(_ trackID: UUID) { edit { try $0.toggleFavorite(trackID) } }
    @discardableResult
    func createPlaylist(named name: String) -> UUID? {
        do {
            try commit { try $0.createPlaylist(named: name) }
            return catalog.playlists.last?.id
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
    func renamePlaylist(_ id: UUID, to name: String) { edit { try $0.renamePlaylist(id, to: name) } }
    func deletePlaylist(_ id: UUID) { edit { try $0.deletePlaylist(id) } }
    func addTrack(_ trackID: UUID, to playlistID: UUID) { edit { try $0.addTrack(trackID, to: playlistID) } }
    func removeTrack(_ trackID: UUID, from playlistID: UUID) { edit { try $0.removeTrack(trackID, from: playlistID) } }
    func moveTracks(in id: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int) {
        edit { try $0.moveTracks(in: id, fromOffsets: offsets, toOffset: destination) }
    }
    func recordPlay(_ trackID: UUID) { edit { $0.recordPlay(trackID) } }
    func clearHistory() { edit { $0.clearHistory() } }

    private func edit(_ change: (inout LibraryCatalog) throws -> Void) {
        do { try commit(change) } catch { errorMessage = error.localizedDescription }
    }

    private func commit(_ change: (inout LibraryCatalog) throws -> Void) throws {
        guard let storage else { throw CatalogError.invalidIndex }
        var updated = catalog
        try change(&updated)
        try storage.save(updated)
        catalog = updated
    }
}
