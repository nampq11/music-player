import Foundation

public struct PlayEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let trackID: UUID
    public let date: Date
    /// Absent on legacy records: do not invent a duration from track length.
    var measuredDays: [Int: Double]?
}

public enum CatalogError: LocalizedError, Equatable {
    case invalidIndex, unknownVersion, invalidName, duplicateName, duplicateTrack, notFound
    case previousLibrary, storageBusy, storageUnavailable, staleStorage, invalidMetadata, staleAudit

    public var errorDescription: String? {
        switch self {
        case .invalidIndex: "The library contains invalid or conflicting records. The index was not changed."
        case .unknownVersion: "This library was saved by an unsupported version. The index was not changed."
        case .invalidMetadata: "Enter valid descriptive metadata within the field limits."
        case .invalidName: "Enter a playlist name of 1 to 100 characters."
        case .duplicateName: "A playlist with this name already exists."
        case .duplicateTrack: "This file is already in the library."
        case .notFound: "This item is no longer in the library."
        case .previousLibrary:
            "A previous test library was found. Export its metadata with the older app and keep the original audio separately. Use an explicitly prepared fresh test installation. Nothing was removed."
        case .storageBusy: "The library is busy. Try again."
        case .storageUnavailable: "The library could not be saved. Check available storage."
        case .staleAudit: "The library changed during the check. Run Check Library again."
        case .staleStorage: "The library changed on disk. Close and reopen Fermata before editing."
        }
    }
}

public enum SongOrder: String, Codable, CaseIterable, Sendable {
    case title = "Title"
    case artist = "Artist"
    case album = "Album"
    case newest = "Recently added"
}

/// One durable catalog makes removing a track and all personal references a single index write.
public struct LibraryCatalog: Codable, Equatable, Sendable {
    public private(set) var tracks: [Track] = []
    public internal(set) var playlists: [Playlist] = []
    public internal(set) var folders: [PlaylistFolder] = []
    public private(set) var favoriteIDs: Set<UUID> = []
    public private(set) var hiddenTrackIDs: Set<UUID> = []
    public private(set) var history: [PlayEvent] = []
    private var listeningArchive = ListeningArchive()
    public private(set) var activeListeningEventID: UUID?
    public private(set) var pins: [LibraryPin] = []
    public private(set) var smartPlaylists: [SmartPlaylist] = []
    public var songOrder: SongOrder?
    public static let historyLimit = 500
    private let version = 2

    public init() {}

    struct Snapshot {
        var tracks: [Track] = []
        var playlists: [Playlist] = []
        var folders: [PlaylistFolder] = []
        var favoriteIDs: Set<UUID> = []
        var hiddenTrackIDs: Set<UUID> = []
        var history: [PlayEvent] = []
        var listeningArchive = ListeningArchive()
        var activeListeningEventID: UUID?
        var pins: [LibraryPin] = []
        var smartPlaylists: [SmartPlaylist] = []
        var songOrder: SongOrder?
    }

    var snapshot: Snapshot {
        Snapshot(
            tracks: tracks, playlists: playlists, folders: folders, favoriteIDs: favoriteIDs,
            hiddenTrackIDs: hiddenTrackIDs, history: history, listeningArchive: listeningArchive,
            activeListeningEventID: activeListeningEventID, pins: pins, smartPlaylists: smartPlaylists,
            songOrder: songOrder)
    }

    init(snapshot: Snapshot) throws {
        tracks = snapshot.tracks
        playlists = snapshot.playlists
        folders = snapshot.folders
        favoriteIDs = snapshot.favoriteIDs
        hiddenTrackIDs = snapshot.hiddenTrackIDs
        history = snapshot.history
        listeningArchive = snapshot.listeningArchive
        activeListeningEventID = snapshot.activeListeningEventID
        pins = snapshot.pins
        smartPlaylists = snapshot.smartPlaylists
        songOrder = snapshot.songOrder
        try validate()
    }

    private enum CodingKeys: String, CodingKey {
        case version, tracks, playlists, favoriteIDs, history, songOrder, pins, folders, hiddenTrackIDs,
            listeningArchive, activeListeningEventID, smartPlaylists
    }

    public init(from decoder: Decoder) throws {
        if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            let storedVersion = try fields.decode(Int.self, forKey: .version)
            guard (1...2).contains(storedVersion) else { throw CatalogError.unknownVersion }
            tracks = try fields.decode([Track].self, forKey: .tracks)
            if storedVersion == 1 {
                playlists = try fields.decode([LegacyPlaylist].self, forKey: .playlists).map(\.migrated)
            } else {
                playlists = try fields.decode([Playlist].self, forKey: .playlists)
            }
            if fields.contains(.folders) {
                let list = try fields.nestedUnkeyedContainer(forKey: .folders)
                guard let count = list.count, count <= PlaylistFolder.countLimit else {
                    throw CatalogError.invalidIndex
                }
                folders = try fields.decode([PlaylistFolder].self, forKey: .folders)
            }
            favoriteIDs = try fields.decode(Set<UUID>.self, forKey: .favoriteIDs)
            hiddenTrackIDs = try fields.decodeIfPresent(Set<UUID>.self, forKey: .hiddenTrackIDs) ?? []
            history = try fields.decode([PlayEvent].self, forKey: .history)
            listeningArchive =
                try fields.decodeIfPresent(ListeningArchive.self, forKey: .listeningArchive) ?? ListeningArchive()
            activeListeningEventID = try fields.decodeIfPresent(UUID.self, forKey: .activeListeningEventID)
            songOrder = try fields.decodeIfPresent(SongOrder.self, forKey: .songOrder)
            smartPlaylists = try fields.decodeIfPresent([SmartPlaylist].self, forKey: .smartPlaylists) ?? []
            pins = try fields.decodeIfPresent([LibraryPin].self, forKey: .pins) ?? []
        } else {
            tracks = try decoder.singleValueContainer().decode([Track].self).map(\.migratedFromLegacyArray)
        }
        try validate()
    }

    private func validate() throws {
        let ids = Set(tracks.map(\.id))
        guard ids.count == tracks.count, tracks.allSatisfy(Self.validTrack),
            Set(tracks.map { $0.fileName.lowercased() }).count == tracks.count,
            favoriteIDs.isSubset(of: ids), hiddenTrackIDs.isSubset(of: ids),
            Set(smartPlaylists.map(\.id)).count == smartPlaylists.count,
            Set(smartPlaylists.map { Self.nameKey($0.name) }).count == smartPlaylists.count,
            Set(playlists.map(\.id)).count == playlists.count,
            playlists.allSatisfy({ playlist in
                Self.isValidName(playlist.name) && playlist.hasValidMembership(in: ids)
            }),
            Set(playlists.map { Self.nameKey($0.name) }).count == playlists.count,
            PlaylistFolder.isValidHierarchy(folders, playlists: playlists),
            history.count <= Self.historyLimit, Set(history.map(\.id)).count == history.count,
            history.allSatisfy({
                ids.contains($0.trackID) && ListeningPeriod.day($0.date) != nil
                    && ($0.measuredDays.map(ListeningProgress.validDays) ?? true)
            }),
            listeningArchive.isValid(for: ids),
            activeListeningEventID.map({ $0 == history.first?.id && history.first?.measuredDays != nil }) ?? true
        else { throw CatalogError.invalidIndex }
        if !pins.isEmpty {
            let index = PinIndex(tracks: tracks, playlists: playlists, smartPlaylists: smartPlaylists)
            let identities = pins.compactMap { index.identity($0.target) }
            guard Set(pins.map(\.id)).count == pins.count,
                identities.count == pins.count, Set(identities).count == pins.count
            else { throw CatalogError.invalidIndex }
        }
    }

    public var recentlyPlayed: [Track] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var seen = Set<UUID>()
        return history.compactMap { seen.insert($0.trackID).inserted ? byID[$0.trackID] : nil }
    }

    public mutating func insert(_ track: Track) throws {
        guard Self.validTrack(track), !tracks.contains(where: { $0.id == track.id }) else {
            throw CatalogError.invalidIndex
        }
        if let hash = track.contentHash, tracks.contains(where: { $0.contentHash == hash }) {
            throw CatalogError.duplicateTrack
        }
        tracks.append(track)
    }

    /// Apply a completed scan to the current catalog: a concurrent removal must never resurrect a song.
    public mutating func applyAlbumTags(_ updates: [UUID: AlbumTags]) {
        var former: [Track] = []
        for index in tracks.indices where tracks[index].albumTags == nil {
            if let tags = updates[tracks[index].id] {
                let previous = tracks[index]
                tracks[index].albumTags = tags
                if AlbumKey(previous) != AlbumKey(tracks[index]) { former.append(previous) }
            }
        }
        if !former.isEmpty { reconcilePins(formerTracks: former) }
    }

    public mutating func applyDescriptiveTags(_ updates: [UUID: DescriptiveTags]) {
        for index in tracks.indices {
            guard let tags = updates[tracks[index].id] else { continue }
            tracks[index].descriptiveTags = tracks[index].descriptiveTags?.fillingMissing(from: tags) ?? tags
        }
    }

    /// Keep imported values independent of user edits. A completed scan never replaces an existing credit.
    public mutating func applyCredits(_ updates: [UUID: MetadataValues]) {
        for index in tracks.indices {
            if let values = updates[tracks[index].id], values.containsOnlyCredits {
                tracks[index].credits = tracks[index].credits?.fillingMissing(from: values) ?? values
            }
        }
    }

    public mutating func setMetadataOverrides(_ values: MetadataValues?, for id: UUID) throws {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { throw CatalogError.notFound }
        let former = tracks[index]
        tracks[index].metadataOverrides = values?.isEmpty == false ? values : nil
        if former.artist != tracks[index].artist || AlbumKey(former) != AlbumKey(tracks[index]) {
            reconcilePins(formerTracks: [former])
        }
    }

    /// Backup matching proved one-to-one content identity. The subsequent organization restore reconciles pins.
    mutating func restoreTrackMetadata(
        _ metadata: [UUID: (overrides: MetadataValues?, tags: DescriptiveTags?, credits: MetadataValues?)]
    ) {
        for index in tracks.indices {
            guard let values = metadata[tracks[index].id] else { continue }
            tracks[index].metadataOverrides = values.overrides
            if let credits = values.credits {
                tracks[index].credits = tracks[index].credits?.fillingMissing(from: credits) ?? credits
            }
            if let tags = values.tags {
                tracks[index].descriptiveTags = tracks[index].descriptiveTags?.fillingMissing(from: tags) ?? tags
            }
        }
    }

    /// Refresh only current, uninspected records; never restore a song deleted during the scan.
    public mutating func applyReplayGainTags(_ updates: [UUID: ReplayGainTags]) {
        for index in tracks.indices where tracks[index].replayGain == nil {
            if let tags = updates[tracks[index].id] { tracks[index].replayGain = tags }
        }
    }

    public mutating func remove(_ trackID: UUID) throws {
        guard !removeTracks([trackID]).isEmpty else { throw CatalogError.notFound }
    }

    /// The confirmed selection is intersected with the current catalog, never restored from a stale snapshot.
    public mutating func removeTracks(_ ids: Set<UUID>) -> [Track] {
        let removed = tracks.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return [] }
        let removedIDs = Set(removed.map(\.id))
        tracks.removeAll { removedIDs.contains($0.id) }
        favoriteIDs.subtract(removedIDs)
        hiddenTrackIDs.subtract(removedIDs)
        history.removeAll { removedIDs.contains($0.trackID) }
        if history.first?.id != activeListeningEventID { activeListeningEventID = nil }
        listeningArchive.removeTracks(removedIDs)
        for index in playlists.indices { playlists[index].entries.removeAll { removedIDs.contains($0.trackID) } }
        reconcilePins(formerTracks: removed)
        return removed
    }

    public mutating func toggleFavorite(_ trackID: UUID) throws {
        guard tracks.contains(where: { $0.id == trackID }) else { throw CatalogError.notFound }
        if !favoriteIDs.insert(trackID).inserted { favoriteIDs.remove(trackID) }
    }

    /// This preference affects generated choices, never manual playback, queue membership or Favorites.
    public mutating func setHidden(_ hidden: Bool, trackID: UUID) throws {
        guard tracks.contains(where: { $0.id == trackID }) else { throw CatalogError.notFound }
        if hidden { hiddenTrackIDs.insert(trackID) } else { hiddenTrackIDs.remove(trackID) }
    }

    @discardableResult
    public mutating func recordPlay(_ trackID: UUID, on date: Date = Date(), eventID: UUID = UUID()) -> Bool {
        guard tracks.contains(where: { $0.id == trackID }), ListeningPeriod.day(date) != nil,
            !history.contains(where: { $0.id == eventID })
        else { return false }
        history.insert(PlayEvent(id: eventID, trackID: trackID, date: date, measuredDays: [:]), at: 0)
        activeListeningEventID = eventID
        if history.count > Self.historyLimit { listeningArchive.collect(history.removeLast()) }
        return true
    }

    @discardableResult
    public mutating func applyListeningProgress(_ update: ListeningProgress) -> Bool {
        guard activeListeningEventID == update.eventID, history.first?.id == update.eventID,
            ListeningProgress.validDays(update.days), let previous = history.first?.measuredDays
        else { return false }
        // A previous process may have checkpointed just before a structural catalog save.
        history[0].measuredDays = previous.merging(update.days, uniquingKeysWith: max)
        return true
    }

    public var listeningTotals: [UUID: ListeningTotal] { listeningReport().tracks }

    public func listeningReport(period: ListeningPeriod = .all, at date: Date = Date(), previous: Bool = false)
        -> ListeningReport
    {
        ListeningReport(
            history: history, archive: listeningArchive, interval: period.interval(at: date, previous: previous))
    }

    public mutating func removeHistoryEvent(_ id: UUID) {
        history.removeAll { $0.id == id }
        if activeListeningEventID == id { activeListeningEventID = nil }
    }

    /// Remove exactly the previewed whole UTC days. Durations on either side of midnight remain on their own day.
    @discardableResult
    public mutating func removeListening(in interval: DateInterval) -> Bool {
        guard let days = ListeningPeriod.days(in: interval), !days.isEmpty,
            ListeningPeriod.date(days.lowerBound) == interval.start,
            ListeningPeriod.date(days.upperBound) == interval.end,
            listeningArchive.compactedThrough.map({ $0 < days.lowerBound }) ?? true
        else { return false }
        activeListeningEventID = nil  // A delayed progress checkpoint may not restore removed listening.
        listeningArchive.removeDays(days)
        var kept: [PlayEvent] = []
        for var event in history {
            event.measuredDays = event.measuredDays?.filter { !days.contains($0.key) }
            if let start = ListeningPeriod.day(event.date), days.contains(start) {
                // Removing the start must not also erase actual listening in a different period.
                for (day, seconds) in event.measuredDays ?? [:] {
                    listeningArchive.add(ListeningTotal(listenedSeconds: seconds), on: day, trackID: event.trackID)
                }
            } else {
                kept.append(event)
            }
        }
        history = kept
        listeningArchive.compact()
        return true
    }

    public mutating func clearHistory() {
        history.removeAll()
        listeningArchive = ListeningArchive()
        activeListeningEventID = nil
    }

    public mutating func saveSmartPlaylist(_ playlist: SmartPlaylist) throws {
        guard
            !smartPlaylists.contains(where: {
                $0.id != playlist.id && Self.nameKey($0.name) == Self.nameKey(playlist.name)
            })
        else { throw CatalogError.duplicateName }
        if let index = smartPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            smartPlaylists[index] = playlist
        } else {
            smartPlaylists.append(playlist)
        }
    }

    public mutating func deleteSmartPlaylist(_ id: UUID) {
        smartPlaylists.removeAll { $0.id == id }
        pins.removeAll { $0.target == .smart(.saved(id)) }
    }

    public mutating func deletePlaylist(_ id: UUID) throws {
        let index = try playlistIndex(id)
        playlists.remove(at: index)
        pins.removeAll { $0.target == .playlist(id) }
    }

    /// Called only with the validated, remapped contents of a backup preview.
    mutating func restoreOrganization(
        playlists: [Playlist], folders: [PlaylistFolder] = [], favorites: Set<UUID>, order: SongOrder,
        formerTracks: [Track] = []
    ) {
        self.playlists = playlists
        self.folders = folders
        favoriteIDs = favorites
        songOrder = order
        reconcilePins(formerTracks: formerTracks)
    }

    public func isPinned(_ target: LibraryPinTarget) -> Bool {
        switch target {
        case .song, .playlist, .favorites, .recent, .smart:
            return pins.contains { $0.target == target }
        case .album, .artist:
            guard !pins.isEmpty else { return false }
            let index = PinIndex(tracks: tracks, playlists: playlists, smartPlaylists: smartPlaylists)
            guard let identity = index.identity(target) else { return false }
            return pins.contains { index.identity($0.target) == identity }
        }
    }

    public mutating func setPinned(_ pinned: Bool, target: LibraryPinTarget) throws {
        let index = PinIndex(tracks: tracks, playlists: playlists, smartPlaylists: smartPlaylists)
        guard let identity = index.identity(target) else { throw CatalogError.notFound }
        if let existing = pins.firstIndex(where: { index.identity($0.target) == identity }) {
            if !pinned { pins.remove(at: existing) }
        } else if pinned {
            pins.append(LibraryPin(id: UUID(), target: target))
        }
    }

    public mutating func removePin(_ id: UUID) {
        pins.removeAll { $0.id == id }
    }

    public mutating func movePins(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        pins = pins.moved(fromOffsets: offsets, toOffset: destination)
    }

    private mutating func reconcilePins(formerTracks: [Track] = []) {
        guard !pins.isEmpty else { return }
        let index = PinIndex(tracks: tracks, playlists: playlists, smartPlaylists: smartPlaylists)
        let former = Dictionary(uniqueKeysWithValues: formerTracks.map { ($0.id, $0) })
        let albums = former.isEmpty ? [:] : Dictionary(tracks.lazy.map { (AlbumKey($0), $0.id) }) { first, _ in first }
        let artists = former.isEmpty ? [:] : Dictionary(tracks.lazy.map { ($0.artist, $0.id) }) { first, _ in first }
        var seen = Set<PinIdentity>()
        pins = pins.compactMap { pin in
            var updated = pin
            // If an anchor disappears or leaves its group, preserve the pin when that group survives.
            switch pin.target {
            case .album(let id):
                if let old = former[id], index.identity(pin.target) != .album(AlbumKey(old)),
                    let replacement = albums[AlbumKey(old)]
                {
                    updated.target = .album(replacement)
                }
            case .artist(let id):
                if let old = former[id], index.identity(pin.target) != .artist(old.artist),
                    let replacement = artists[old.artist]
                {
                    updated.target = .artist(replacement)
                }
            default: break
            }
            // A metadata refresh can merge groups; the earliest pin keeps its position.
            guard let identity = index.identity(updated.target), seen.insert(identity).inserted else { return nil }
            return updated
        }
    }

    func playlistIndex(_ id: UUID) throws -> Int {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { throw CatalogError.notFound }
        return i
    }

    private static func validTrack(_ track: Track) -> Bool {
        track.hasOwnedFileName && (track.credits?.containsOnlyCredits ?? true)
            && (track.addedAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
            && track.duration.isFinite && track.duration > 0 && track.byteCount >= 0
            && (track.sampleRate.map { $0.isFinite && $0 > 0 } ?? true) && (track.channels.map { $0 > 0 } ?? true)
            && (track.bitDepth.map { $0 > 0 } ?? true)
            && (track.estimatedBitrate.map { $0.isFinite && $0 > 0 } ?? true)
            && (track.contentHash.map { hash in
                hash.isSHA256Hex
            } ?? true)
    }

    private static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    func acceptedName(_ proposed: String, excluding id: UUID?) throws -> String {
        let name = Self.normalizedName(proposed)
        guard Self.isValidName(name) else { throw CatalogError.invalidName }
        guard !playlists.contains(where: { $0.id != id && Self.nameKey($0.name) == Self.nameKey(name) })
        else { throw CatalogError.duplicateName }
        return name
    }

    /// A valid name is trimmed, 1 to 100 characters long and contains no control characters.
    static func isValidName(_ name: String) -> Bool {
        normalizedName(name) == name && !name.isEmpty && name.count <= 100
            && name.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
