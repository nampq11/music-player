import Foundation

public struct Playlist: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var name: String
    public fileprivate(set) var trackIDs: [UUID]
    public internal(set) var folderID: UUID? = nil

    func hasValidMembership(in ids: Set<UUID>) -> Bool {
        let members = Set(trackIDs)
        return members.count == trackIDs.count && members.isSubset(of: ids)
    }
}

public struct PlayEvent: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let trackID: UUID
    public let date: Date
    /// Absent on legacy records: do not invent a duration from track length.
    var measuredDays: [Int: Double]?
}

public enum CatalogError: LocalizedError, Equatable {
    case invalidIndex, unknownVersion, invalidName, duplicateName, duplicateTrack, notFound

    public var errorDescription: String? {
        switch self {
        case .invalidIndex: "The library contains invalid or conflicting records. The index was not changed."
        case .unknownVersion: "This library was saved by an unsupported version. The index was not changed."
        case .invalidName: "Enter a playlist name of 1 to 100 characters."
        case .duplicateName: "A playlist with this name already exists."
        case .duplicateTrack: "This file is already in the library."
        case .notFound: "This item is no longer in the library."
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
    private let version = 1

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case version, tracks, playlists, favoriteIDs, history, songOrder, pins, folders, hiddenTrackIDs,
            listeningArchive, activeListeningEventID, smartPlaylists
    }

    public init(from decoder: Decoder) throws {
        if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            guard try fields.decode(Int.self, forKey: .version) == 1 else { throw CatalogError.unknownVersion }
            tracks = try fields.decode([Track].self, forKey: .tracks)
            playlists = try fields.decode([Playlist].self, forKey: .playlists)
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
        for index in tracks.indices where tracks[index].albumTags == nil {
            if let tags = updates[tracks[index].id] { tracks[index].albumTags = tags }
        }
        reconcilePins()
    }

    public mutating func applyDescriptiveTags(_ updates: [UUID: DescriptiveTags]) {
        for index in tracks.indices where tracks[index].descriptiveTags == nil {
            if let tags = updates[tracks[index].id] { tracks[index].descriptiveTags = tags }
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
        for index in playlists.indices { playlists[index].trackIDs.removeAll { removedIDs.contains($0) } }
        reconcilePins(removed: removed)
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

    public mutating func createPlaylist(named name: String, in folderID: UUID? = nil, adding trackIDs: [UUID] = [])
        throws
    {
        try requireFolder(folderID)
        let name = try acceptedName(name, excluding: nil)
        let members = try additions(trackIDs, excluding: [])
        playlists.append(Playlist(id: UUID(), name: name, trackIDs: members, folderID: folderID))
    }

    public mutating func renamePlaylist(_ id: UUID, to name: String) throws {
        let i = try playlistIndex(id)
        playlists[i].name = try acceptedName(name, excluding: id)
    }

    public mutating func deletePlaylist(_ id: UUID) throws {
        let i = try playlistIndex(id)
        playlists.remove(at: i)
        pins.removeAll { $0.target == .playlist(id) }
    }

    public mutating func addTrack(_ trackID: UUID, to playlistID: UUID) throws {
        try addTracks([trackID], to: playlistID)
    }

    public mutating func addTracks(_ trackIDs: [UUID], to playlistID: UUID) throws {
        let index = try playlistIndex(playlistID)
        let newMembers = try additions(trackIDs, excluding: playlists[index].trackIDs)
        playlists[index].trackIDs.append(contentsOf: newMembers)
    }

    /// Check the whole selection before mutating. A stale selection must not partially change a playlist.
    private func additions(_ selection: [UUID], excluding members: [UUID]) throws -> [UUID] {
        guard !selection.isEmpty else { return [] }
        if selection.count == 1, let id = selection.first {
            guard tracks.contains(where: { $0.id == id }) else { throw CatalogError.notFound }
            return members.contains(id) ? [] : [id]
        }
        let available = Set(tracks.lazy.map(\.id))
        guard selection.allSatisfy(available.contains) else { throw CatalogError.notFound }
        var seen = Set(members)
        return selection.filter { seen.insert($0).inserted }
    }

    public mutating func removeTrack(_ trackID: UUID, from playlistID: UUID) throws {
        let i = try playlistIndex(playlistID)
        playlists[i].trackIDs.removeAll { $0 == trackID }
    }

    public mutating func moveTracks(in playlistID: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int)
        throws
    {
        let i = try playlistIndex(playlistID)
        playlists[i].trackIDs = playlists[i].trackIDs.moved(fromOffsets: offsets, toOffset: destination)
    }

    /// Called only with the validated, remapped contents of a backup preview.
    mutating func restoreOrganization(
        playlists: [Playlist], folders: [PlaylistFolder] = [], favorites: Set<UUID>, order: SongOrder
    ) {
        self.playlists = playlists
        self.folders = folders
        favoriteIDs = favorites
        songOrder = order
        reconcilePins()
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

    private mutating func reconcilePins(removed: [Track] = []) {
        guard !pins.isEmpty else { return }
        let index = PinIndex(tracks: tracks, playlists: playlists, smartPlaylists: smartPlaylists)
        let former = Dictionary(uniqueKeysWithValues: removed.map { ($0.id, $0) })
        let albums = former.isEmpty ? [:] : Dictionary(tracks.lazy.map { (AlbumKey($0), $0.id) }) { first, _ in first }
        let artists = former.isEmpty ? [:] : Dictionary(tracks.lazy.map { ($0.artist, $0.id) }) { first, _ in first }
        var seen = Set<PinIdentity>()
        pins = pins.compactMap { pin in
            var updated = pin
            // If an anchor disappears, retain the same pin ID/order when its collection survives.
            switch pin.target {
            case .album(let id):
                if let old = former[id], let replacement = albums[AlbumKey(old)] {
                    updated.target = .album(replacement)
                }
            case .artist(let id):
                if let old = former[id], let replacement = artists[old.artist] {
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
        track.hasOwnedFileName && (track.addedAt?.timeIntervalSinceReferenceDate.isFinite ?? true)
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

    private func acceptedName(_ proposed: String, excluding id: UUID?) throws -> String {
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
