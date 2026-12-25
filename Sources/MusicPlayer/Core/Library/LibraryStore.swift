import Foundation
import Observation
import PlayerCore

@MainActor
@Observable
final class LibraryStore {
    private var catalog = LibraryCatalog()
    private let storage: LibraryStorage?
    private(set) var privateListening = UserDefaults.standard.bool(forKey: "privateListening")
    private var importTask: Task<Void, Never>?
    private(set) var importReport: ImportReport?
    private(set) var isCancellingImport = false
    var isImporting: Bool { importTask != nil }
    private(set) var isRefreshingAlbumTags = false
    private(set) var isRemovingTracks = false
    private(set) var isRefreshingReplayGain = false
    var errorMessage: String?
    private(set) var playlistUndo: PlaylistMembershipUndo?

    /// Playback checkpoints are stored in the library's container, beside its index.
    var checkpointDirectory: URL? { storage?.root }
    var tracks: [Track] { catalog.tracks }
    var playlists: [Playlist] { catalog.playlists }
    var folders: [PlaylistFolder] { catalog.folders }
    var pins: [LibraryPin] { catalog.pins }
    var favoriteIDs: Set<UUID> { catalog.favoriteIDs }
    var hiddenTrackIDs: Set<UUID> { catalog.hiddenTrackIDs }
    var history: [PlayEvent] { catalog.history }
    var smartPlaylists: [SmartPlaylist] { catalog.smartPlaylists }
    var collectionSnapshot: LibraryCatalog { catalog }
    var recentlyPlayed: [Track] { catalog.recentlyPlayed }

    init() {
        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true)
            // Darwin may spell the trusted system container through /var rather than /private/var.
            // Canonicalize only that base, before deriving the owned library path. SQLite rejects links.
            let root = try LibraryStorage.canonicalSystemDirectory(support).appendingPathComponent(
                "MusicPlayer", isDirectory: true)
            let files = try LibraryStorage(at: root)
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

    func recoverQueue(_ bookmark: PlaybackBookmark, excluding unavailable: Set<UUID>) async throws
        -> (queue: PlaybackQueue, position: Double, missingOccurrences: Int, validatedTracks: [Track])
    {
        guard let storage else { throw CatalogError.invalidIndex }
        let snapshot = tracks
        let result = try await bookmark.recoverQueue(using: snapshot, in: storage, excluding: unavailable)
        return (result.queue, result.position, result.missingOccurrences, snapshot)
    }

    func artworkURL(for track: Track) -> URL? {
        guard track.artworkAvailable == true else { return nil }
        return storage?.artworkURL(for: track.id)
    }

    // MARK: - Import and metadata refresh

    func importFiles(_ urls: [URL]) {
        guard !isImporting, !urls.isEmpty else { return }
        guard let storage else {
            errorMessage = "Library storage is unavailable."
            return
        }
        importReport = ImportReport()
        importTask = Task {
            defer {
                importTask = nil
                isCancellingImport = false
            }
            await AudioImport.runBatch(
                urls, storage: storage,
                accept: { track in try await commitImportedTrack(track, storage: storage) },
                update: { importReport = $0 })
        }
    }

    func cancelImport() {
        guard let importTask else { return }
        isCancellingImport = true
        importTask.cancel()
    }

    func dismissImportReport() {
        if !isImporting { importReport = nil }
    }

    private func commitImportedTrack(_ candidate: Track, storage: LibraryStorage) async throws {
        // Earlier app versions have no digest. Read a snapshot off-actor, then reject if any matching legacy
        // identity still exists; a removal while comparing one duplicate must not hide another duplicate.
        let matches = try await storage.matchingLegacyTracks(for: candidate, among: tracks)
        try Task.checkCancellation()
        if !matches.isEmpty, tracks.contains(where: { matches.contains($0.id) }) { throw CatalogError.duplicateTrack }
        try commit { try $0.insert(candidate) }
    }

    func refreshAlbumTags(trackID: UUID? = nil) async {
        guard !isRefreshingAlbumTags, let storage else { return }
        let missing = tracks.filter { track in
            if let trackID { return track.id == trackID }
            return track.albumTags == nil || track.descriptiveTags == nil || track.credits == nil
        }
        guard !missing.isEmpty else { return }
        isRefreshingAlbumTags = true
        defer { isRefreshingAlbumTags = false }
        do {
            let updates = try await AudioImport.refreshLibraryTags(for: missing, storage: storage)
            try Task.checkCancellation()
            if !updates.isEmpty {
                try commit {
                    $0.applyAlbumTags(updates.mapValues(\.album))
                    $0.applyDescriptiveTags(updates.mapValues(\.descriptive))
                    $0.applyCredits(updates.mapValues(\.credits))
                }
            }
            if updates.count < missing.count {
                errorMessage = "Some stored files could not be read. Their track details can be refreshed later."
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setMetadataOverrides(_ values: MetadataValues?, for id: UUID) throws {
        try commit { try $0.setMetadataOverrides(values, for: id) }
    }

    func refreshReplayGainTags() async {
        guard !isRefreshingReplayGain, let storage else { return }
        let missing = tracks.filter { $0.replayGain == nil }
        guard !missing.isEmpty else { return }
        isRefreshingReplayGain = true
        defer { isRefreshingReplayGain = false }
        do {
            let updates = try await AudioImport.refreshReplayGainTags(for: missing, storage: storage)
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

    // MARK: - Lyrics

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

    // MARK: - Storage and track removal

    func auditLibrary(
        verifyContent: Bool, progress: @MainActor @Sendable (Int, Int) -> Void
    ) async throws -> LibraryAuditReport {
        guard let storage else { throw CatalogError.invalidIndex }
        guard !isImporting, !isRemovingTracks else { throw CatalogError.staleAudit }
        let snapshot = tracks
        let fingerprint: LibraryStorage.AuditFingerprint? =
            verifyContent
            ? { url, size in
                try AudioImport.fingerprint(url, maximumBytes: size)
            } : nil
        let report = try await storage.audit(tracks: snapshot, fingerprint: fingerprint, progress: progress)
        try Task.checkCancellation()
        guard snapshot == tracks, !isImporting, !isRemovingTracks else { throw CatalogError.staleAudit }
        return report
    }

    func storageUsage(for tracks: [Track]) async throws -> LibraryStorageUsage {
        guard let storage else { throw CatalogError.invalidIndex }
        return try await storage.usage(for: tracks)
    }

    func removeTrack(_ trackID: UUID) {
        Task { await removeTracks([trackID]) }
    }

    /// Once catalog removal succeeds, finish best-effort file cleanup even if the screen is dismissed.
    @discardableResult
    func removeTracks(_ ids: Set<UUID>) async -> Bool {
        guard !isRemovingTracks else {
            errorMessage = "Wait for the current library removal to finish."
            return false
        }
        guard let storage else {
            errorMessage = "Library storage is unavailable."
            return false
        }
        do {
            let committed = try storage.commitRemoval(ids, from: catalog)
            guard !committed.removed.isEmpty else { return true }
            isRemovingTracks = true
            defer { isRemovingTracks = false }
            // Queue reconciliation observes the new catalog; a crash also restores against this catalog.
            catalog = committed.catalog
            let failed = await storage.discardRemovedTracks(committed.removed)
            if failed > 0 {
                errorMessage =
                    "Removed from the library, but stored files for \(failed) song(s) could not be fully deleted."
            }
            return true
        } catch {
            errorMessage = "No songs were removed. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Library organization

    var songOrder: SongOrder {
        // The previous app stored this preference in UserDefaults; do not reset it on upgrade.
        catalog.songOrder ?? UserDefaults.standard.string(forKey: "librarySongOrder").flatMap(SongOrder.init(rawValue:))
            ?? .title
    }

    func setSongOrder(_ order: SongOrder) { edit { $0.songOrder = order } }

    func setHidden(_ hidden: Bool, trackID: UUID) { edit { try $0.setHidden(hidden, trackID: trackID) } }
    func toggleFavorite(_ trackID: UUID) { edit { try $0.toggleFavorite(trackID) } }

    func isPinned(_ target: LibraryPinTarget) -> Bool { catalog.isPinned(target) }
    func setPinned(_ pinned: Bool, target: LibraryPinTarget) { edit { try $0.setPinned(pinned, target: target) } }
    func removePin(_ id: UUID) { edit { $0.removePin(id) } }
    func movePins(fromOffsets offsets: IndexSet, toOffset destination: Int, expected: [UUID]) {
        // A background catalog change must not reinterpret move offsets for different pins.
        guard catalog.pins.map(\.id) == expected else { return }
        edit { $0.movePins(fromOffsets: offsets, toOffset: destination) }
    }

    // MARK: - Playlists and folders

    func songs(in playlists: [Playlist]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        return playlists.flatMap { playlist in playlist.entries.compactMap { byID[$0.trackID] } }
    }

    func saveSmartPlaylist(_ playlist: SmartPlaylist, replacing original: SmartPlaylist?) throws {
        guard smartPlaylists.first(where: { $0.id == playlist.id }) == original else { throw CatalogError.notFound }
        try commit { try $0.saveSmartPlaylist(playlist) }
    }
    func deleteSmartPlaylist(_ id: UUID) { edit { $0.deleteSmartPlaylist(id) } }

    func createFolder(named name: String, in parentID: UUID?) {
        edit { _ = try $0.createFolder(named: name, in: parentID) }
    }
    func renameFolder(_ id: UUID, to name: String) { edit { try $0.renameFolder(id, to: name) } }
    func deleteFolder(_ id: UUID) { edit { try $0.deleteFolder(id) } }
    func moveFolder(_ id: UUID, into parentID: UUID?) { edit { try $0.moveFolder(id, into: parentID) } }
    func movePlaylist(_ id: UUID, toFolder parentID: UUID?) { edit { try $0.movePlaylist(id, toFolder: parentID) } }
    func excludedFolderDestinations(for id: UUID) -> Set<UUID> { catalog.excludedFolderDestinations(for: id) }

    func reorderFolders(in parent: UUID?, fromOffsets offsets: IndexSet, toOffset destination: Int, expected: [UUID]) {
        guard catalog.folders(in: parent).map(\.id) == expected else { return }
        edit { $0.reorderFolders(in: parent, fromOffsets: offsets, toOffset: destination) }
    }

    func createPlaylist(named name: String, in folderID: UUID? = nil) {
        edit { try $0.createPlaylist(named: name, in: folderID) }
    }
    func renamePlaylist(_ id: UUID, to name: String) { edit { try $0.renamePlaylist(id, to: name) } }
    func deletePlaylist(_ id: UUID) { edit { try $0.deletePlaylist(id) } }

    /// A batch publishes both the catalog and its reversible membership change only after one durable save.
    func changeMembership(_ change: (inout LibraryCatalog) throws -> Void) throws {
        let before = catalog.playlists
        try commit(change)
        if let undo = PlaylistMembershipUndo(before: before, after: catalog.playlists) { playlistUndo = undo }
    }

    func undoMembership() {
        guard let undo = playlistUndo else { return }
        do {
            try commit { try undo.apply(to: &$0) }
            playlistUndo = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func moveTracks(in id: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int, expected: [PlaylistEntry]) {
        do {
            try changeMembership { catalog in
                guard catalog.playlists.first(where: { $0.id == id })?.entries == expected else {
                    throw PlaylistEditError.changed
                }
                try catalog.moveTracks(in: id, fromOffsets: offsets, toOffset: destination)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func removeEntries(_ selected: Set<UUID>, from playlist: UUID) {
        do {
            try changeMembership { try $0.removeEntries(selected, from: playlist) }
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Listening history and privacy

    var listeningTotals: [UUID: ListeningTotal] { catalog.listeningTotals }
    func listeningReport(_ period: ListeningPeriod, at date: Date, previous: Bool) -> ListeningReport {
        catalog.listeningReport(period: period, at: date, previous: previous)
    }

    func setPrivateListening(_ enabled: Bool) {
        privateListening = enabled
        UserDefaults.standard.set(enabled, forKey: "privateListening")
    }

    func recordPlay(_ trackID: UUID, eventID: UUID) -> Bool {
        guard !privateListening, let storage else { return false }
        do {
            var updated = catalog
            guard updated.recordPlay(trackID, eventID: eventID) else { return false }
            try storage.save(updated, replacing: catalog)
            catalog = updated
            return true
        } catch {
            errorMessage = "This play could not be recorded. Check available storage."
            return false
        }
    }

    func checkpointListening(_ progress: ListeningProgress) {
        guard !privateListening, let storage else { return }
        var updated = catalog
        guard updated.applyListeningProgress(progress) else { return }
        do {
            // No full-library serialization on the periodic media clock.
            try storage.saveListeningProgress(progress)
            catalog = updated
        } catch {
            errorMessage = "Listening time could not be saved. Check available storage."
        }
    }

    func removeHistoryEvent(_ id: UUID) { eraseListening { $0.removeHistoryEvent(id) } }
    func removeListening(in interval: DateInterval) {
        eraseListening { catalog in
            guard catalog.removeListening(in: interval) else { throw CatalogError.invalidIndex }
        }
    }
    func clearHistory() { eraseListening { $0.clearHistory() } }

    private func eraseListening(_ change: (inout LibraryCatalog) throws -> Void) {
        guard let storage else { return }
        do {
            var updated = catalog
            try change(&updated)
            try storage.saveRemovingListening(updated, replacing: catalog)
            catalog = updated
        } catch { errorMessage = "Listening data could not be removed. \(error.localizedDescription)" }
    }

    // MARK: - Playlist interchange

    func previewPlaylist(_ document: PlaylistInterchange, mediaFolder: URL? = nil) async throws -> PlaylistFiles.Preview
    {
        guard let storage else { throw CatalogError.invalidIndex }
        return try await PlaylistFiles.preview(document, tracks: tracks, storage: storage, folder: mediaFolder)
    }

    func createImportedPlaylist(
        named name: String, in folderID: UUID?, trackIDs: [UUID], preview: PlaylistFiles.Preview
    )
        throws
    {
        guard let storage, !trackIDs.isEmpty, trackIDs.count <= PlaylistInterchange.maxEntries else {
            throw PlaylistInterchangeError.invalid
        }
        let before = Dictionary(uniqueKeysWithValues: preview.tracks.map { ($0.id, $0) })
        let current = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        for id in Set(trackIDs) {
            guard let track = current[id], track == before[id], let url = storage.readableAudioURL(for: track),
                (try? ImportSource(url, folder: storage.root).validateFile(at: url)) != nil
            else { throw PlaylistInterchangeError.libraryChanged }
        }
        try commit { _ = try $0.createPlaylist(named: name, in: folderID, adding: trackIDs, duplicates: .addAnyway) }
    }

    func exportPlaylistManifest(_ playlistID: UUID) async throws -> Data {
        guard let storage, let playlist = playlists.first(where: { $0.id == playlistID }) else {
            throw CatalogError.notFound
        }
        return try await PlaylistFiles.exportManifest(playlist: playlist, tracks: tracks, storage: storage)
    }

    func exportPlaylistM3U(_ playlistID: UUID, to folder: URL) async throws -> URL {
        guard let storage, let playlist = playlists.first(where: { $0.id == playlistID }) else {
            throw CatalogError.notFound
        }
        return try await PlaylistFiles.exportM3U(playlist: playlist, tracks: tracks, storage: storage, folder: folder)
    }

    // MARK: - Backup and restore

    func exportBackup() async throws -> Data {
        guard let storage else { throw CatalogError.invalidIndex }
        return try await BackupFiles.export(catalog: catalog, order: songOrder, storage: storage)
    }

    func previewBackup(at url: URL) async throws -> LibraryBackup.Preview {
        guard let storage else { throw CatalogError.invalidIndex }
        return try await BackupFiles.preview(url, catalog: catalog, storage: storage)
    }

    func restore(_ preview: LibraryBackup.Preview) throws {
        guard let storage else { throw CatalogError.invalidIndex }
        catalog = try preview.restore(replacing: catalog, in: storage)
        playlistUndo = nil
    }

    // MARK: - Catalog transactions

    private func edit(_ change: (inout LibraryCatalog) throws -> Void) {
        do { try commit(change) } catch { errorMessage = error.localizedDescription }
    }

    private func commit(_ change: (inout LibraryCatalog) throws -> Void) throws {
        guard let storage else { throw CatalogError.invalidIndex }
        var updated = catalog
        try change(&updated)
        try storage.save(updated, replacing: catalog)
        catalog = updated
    }
}
