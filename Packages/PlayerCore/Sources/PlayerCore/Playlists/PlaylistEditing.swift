import Foundation

/// An entry is identified within its playlist. Several entries can reference the same local audio.
public struct PlaylistEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let trackID: UUID
}

public struct Playlist: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var name: String
    public internal(set) var entries: [PlaylistEntry]
    public internal(set) var folderID: UUID?
    public var trackIDs: [UUID] { entries.map(\.trackID) }

    init(id: UUID, name: String, entries: [PlaylistEntry], folderID: UUID?) {
        self.id = id
        self.name = name
        self.entries = entries
        self.folderID = folderID
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: PlaylistField.self)
        guard !fields.contains(.trackIDs) else { throw CatalogError.invalidIndex }
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        entries = try fields.decode([PlaylistEntry].self, forKey: .entries)
        folderID = try fields.decodeIfPresent(UUID.self, forKey: .folderID)
    }

    func hasValidMembership(in ids: Set<UUID>) -> Bool {
        Set(entries.map(\.id)).count == entries.count && entries.allSatisfy { ids.contains($0.trackID) }
    }

    /// A query compares tracks, with source position breaking ties. Consume each matching occurrence in order.
    public func projectedEntries(for tracks: [Track]) -> [PlaylistEntry] {
        var remaining = Dictionary(grouping: entries.reversed(), by: \.trackID)
        return tracks.compactMap { remaining[$0.id]?.popLast() }
    }
}

private enum PlaylistField: String, CodingKey { case id, name, entries, trackIDs, folderID }

/// Old catalogs and v1/v2 backups required each track ID to occur at most once per playlist.
/// Reusing that ID within its playlist makes repeated reads deterministic, even before the next save.
struct LegacyPlaylist: Decodable {
    let id: UUID
    let name: String
    let trackIDs: [UUID]
    let folderID: UUID?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: PlaylistField.self)
        guard !fields.contains(.entries) else { throw CatalogError.invalidIndex }
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        trackIDs = try fields.decode([UUID].self, forKey: .trackIDs)
        folderID = try fields.decodeIfPresent(UUID.self, forKey: .folderID)
    }

    var migrated: Playlist {
        Playlist(id: id, name: name, entries: trackIDs.map { PlaylistEntry(id: $0, trackID: $0) }, folderID: folderID)
    }
}

public enum PlaylistDuplicatePolicy: String, CaseIterable, Sendable {
    case skipExisting = "Skip Existing"
    case addAnyway = "Add Anyway"

    public func countToAdd(_ trackIDs: [UUID], to existing: [PlaylistEntry]) -> Int {
        accepted(trackIDs, existing: existing, trackID: { $0 }).count
    }

    func accepted<T>(_ items: [T], existing: [PlaylistEntry], trackID: (T) -> UUID) -> [T] {
        guard self == .skipExisting else { return items }
        var seen = Set(existing.lazy.map(\.trackID))
        return items.filter { seen.insert(trackID($0)).inserted }
    }
}

public enum PlaylistEditError: LocalizedError {
    case changed
    public var errorDescription: String? { "These playlist entries have changed. Review the selection and try again." }
}

extension LibraryCatalog {
    @discardableResult
    public mutating func createPlaylist(
        named name: String, in folderID: UUID? = nil, adding trackIDs: [UUID] = [],
        duplicates: PlaylistDuplicatePolicy = .skipExisting
    ) throws -> UUID {
        try requireFolder(folderID)
        let id = UUID()
        let new = Playlist(
            id: id, name: try acceptedName(name, excluding: nil),
            entries: try additions(trackIDs, to: [], duplicates: duplicates), folderID: folderID)
        playlists.append(new)
        return id
    }

    public mutating func renamePlaylist(_ id: UUID, to name: String) throws {
        let index = try playlistIndex(id)
        playlists[index].name = try acceptedName(name, excluding: id)
    }

    public mutating func addTrack(_ trackID: UUID, to playlistID: UUID) throws {
        try addTracks([trackID], to: playlistID)
    }

    public mutating func addTracks(
        _ trackIDs: [UUID], to playlistID: UUID, duplicates: PlaylistDuplicatePolicy = .skipExisting
    ) throws {
        let index = try playlistIndex(playlistID)
        let entries = try additions(trackIDs, to: playlists[index].entries, duplicates: duplicates)
        playlists[index].entries.append(contentsOf: entries)
    }

    private func additions(_ ids: [UUID], to existing: [PlaylistEntry], duplicates: PlaylistDuplicatePolicy) throws
        -> [PlaylistEntry]
    {
        if ids.count == 1, let id = ids.first {
            guard tracks.contains(where: { $0.id == id }) else { throw CatalogError.notFound }
        } else if !ids.isEmpty {
            let available = Set(tracks.lazy.map(\.id))
            guard ids.allSatisfy(available.contains) else { throw CatalogError.notFound }
        }
        return duplicates.accepted(ids, existing: existing, trackID: { $0 }).map {
            PlaylistEntry(id: UUID(), trackID: $0)
        }
    }

    /// Legacy track-level API removes one occurrence. Exact membership edits use entry IDs instead.
    public mutating func removeTrack(_ trackID: UUID, from playlistID: UUID) throws {
        let index = try playlistIndex(playlistID)
        if let entry = playlists[index].entries.firstIndex(where: { $0.trackID == trackID }) {
            playlists[index].entries.remove(at: entry)
        }
    }

    public mutating func removeEntries(_ selected: Set<UUID>, from playlistID: UUID) throws {
        let index = try playlistIndex(playlistID)
        _ = try selectedEntries(selected, in: playlists[index])
        playlists[index].entries.removeAll { selected.contains($0.id) }
    }

    public mutating func moveTracks(in playlistID: UUID, fromOffsets offsets: IndexSet, toOffset destination: Int)
        throws
    {
        let index = try playlistIndex(playlistID)
        playlists[index].entries = playlists[index].entries.moved(fromOffsets: offsets, toOffset: destination)
    }

    /// Keeps the chosen entries' source order, independent of the temporary search or sort presentation.
    public mutating func reorderEntries(_ selected: Set<UUID>, in playlistID: UUID, before anchor: UUID?) throws {
        let index = try playlistIndex(playlistID)
        let batch = try selectedEntries(selected, in: playlists[index])
        var rest = playlists[index].entries.filter { !selected.contains($0.id) }
        if let anchor {
            guard let destination = rest.firstIndex(where: { $0.id == anchor }) else { throw PlaylistEditError.changed }
            rest.insert(contentsOf: batch, at: destination)
        } else {
            rest.append(contentsOf: batch)
        }
        playlists[index].entries = rest
    }

    public mutating func transferEntries(
        _ selected: Set<UUID>, from source: UUID, to destination: UUID, moving: Bool,
        duplicates: PlaylistDuplicatePolicy
    ) throws {
        let from = try playlistIndex(source)
        let to = try playlistIndex(destination)
        guard from != to else { throw PlaylistEditError.changed }
        let batch = try selectedEntries(selected, in: playlists[from])
        let accepted = duplicates.accepted(batch, existing: playlists[to].entries, trackID: \.trackID)
        if moving {
            let moved = Set(accepted.map(\.id))
            playlists[from].entries.removeAll { moved.contains($0.id) }
        }
        // Legacy playlists can share an occurrence ID. Keep a moved ID whenever it is free at the destination.
        let used = Set(playlists[to].entries.lazy.map(\.id))
        playlists[to].entries.append(
            contentsOf: accepted.map { entry in
                moving && !used.contains(entry.id) ? entry : PlaylistEntry(id: UUID(), trackID: entry.trackID)
            })
    }

    /// Combines into a new playlist in caller-specified playlist order; never destroys or consumes a source.
    @discardableResult
    public mutating func combinePlaylists(
        _ sourceIDs: [UUID], named name: String, in folderID: UUID?, duplicates: PlaylistDuplicatePolicy
    ) throws -> UUID {
        guard !sourceIDs.isEmpty, Set(sourceIDs).count == sourceIDs.count else { throw PlaylistEditError.changed }
        let byID = Dictionary(uniqueKeysWithValues: playlists.map { ($0.id, $0) })
        let tracks = try sourceIDs.flatMap { id -> [UUID] in
            guard let list = byID[id] else { throw PlaylistEditError.changed }
            return list.trackIDs
        }
        return try createPlaylist(named: name, in: folderID, adding: tracks, duplicates: duplicates)
    }

    private func selectedEntries(_ ids: Set<UUID>, in playlist: Playlist) throws -> [PlaylistEntry] {
        let entries = playlist.entries.filter { ids.contains($0.id) }
        guard entries.count == ids.count else { throw PlaylistEditError.changed }
        return entries
    }
}

/// Undo only the touched memberships, never audio, unrelated catalog changes, or a newer playlist edit.
public struct PlaylistMembershipUndo: Sendable {
    private struct Change: Sendable {
        let id: UUID
        let before: [PlaylistEntry]
        let after: [PlaylistEntry]
    }
    private let changes: [Change]

    public init?(before: [Playlist], after: [Playlist]) {
        let previous = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.entries) })
        changes = after.compactMap { list in
            let old = previous[list.id] ?? []
            guard old != list.entries else { return nil }
            return Change(id: list.id, before: old, after: list.entries)
        }
        if changes.isEmpty { return nil }
    }

    public func includes(_ playlistID: UUID) -> Bool { changes.contains { $0.id == playlistID } }

    public func apply(to catalog: inout LibraryCatalog) throws {
        let available = Set(catalog.tracks.lazy.map(\.id))
        let indices = try changes.map { change in
            let index = try catalog.playlistIndex(change.id)
            guard catalog.playlists[index].entries == change.after,
                change.before.allSatisfy({ available.contains($0.trackID) })
            else { throw PlaylistEditError.changed }
            return index
        }
        for (index, change) in zip(indices, changes) { catalog.playlists[index].entries = change.before }
    }
}
