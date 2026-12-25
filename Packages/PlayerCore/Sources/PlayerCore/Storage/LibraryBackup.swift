import Foundation

public enum BackupError: LocalizedError, Equatable {
    case invalid, version, checksum, tooLarge, unreadableOriginal, conflictingIdentity, missingOriginals, stale

    public var errorDescription: String? {
        switch self {
        case .invalid: "This is not a valid Fermata library backup. Nothing was changed."
        case .version: "This backup version is not supported. Nothing was changed."
        case .checksum: "The backup checksum does not match. Choose an intact backup."
        case .tooLarge: "This backup exceeds the supported size. Nothing was changed."
        case .unreadableOriginal: "An older song has no saved fingerprint and its local file cannot be read."
        case .conflictingIdentity:
            "Some songs have conflicting identities or identical audio bytes. Restore with their original library IDs, or resolve duplicate or mismatched originals and export a new backup. Nothing was changed."
        case .missingOriginals: "Import the missing original files, then choose this backup again."
        case .stale: "The library changed after the preview. Choose the backup again before restoring."
        }
    }
}

extension String {
    var isSHA256Hex: Bool {
        utf8.count == 64 && utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// A pathless manifest: display metadata helps locate originals but never establishes identity.
public struct LibraryBackup: Sendable {
    public struct Song: Codable, Identifiable, Sendable {
        public let id: UUID
        public let title: String
        public let artist: String
        public let album: String
        let byteCount: Int64
        let sha256: String
        let descriptiveTags: DescriptiveTags?
        let credits: MetadataValues?
        let metadataOverrides: MetadataValues?
    }

    fileprivate struct Manifest: Encodable, DecodableWithConfiguration, Sendable {
        let songs: [Song]
        let playlists: [Playlist]
        let folders: [PlaylistFolder]
        let favorites: [UUID]
        let songOrder: SongOrder
    }

    fileprivate struct Envelope: Codable {
        let version: Int
        let sha256: String
        let manifest: Data
    }

    public typealias Fingerprint = (sha256: String, byteCount: Int64)
    public static let maxFileBytes = 12 * 1024 * 1024
    private static let maxManifestBytes = 8 * 1024 * 1024
    fileprivate static let maxSongs = 50_000
    fileprivate static let maxPlaylists = 10_000
    private let manifest: Manifest
    private let version: Int

    public init(catalog: LibraryCatalog, songOrder: SongOrder, fingerprint: (Track) throws -> Fingerprint?) throws {
        guard catalog.tracks.count <= Self.maxSongs, catalog.playlists.count <= Self.maxPlaylists else {
            throw BackupError.tooLarge
        }
        let songs = try catalog.tracks.map { track in
            try Task.checkCancellation()
            let digest: String
            if let saved = track.contentHash {
                digest = saved
            } else {
                guard let result = try fingerprint(track), result.byteCount == track.byteCount else {
                    throw BackupError.unreadableOriginal
                }
                digest = result.sha256
            }
            return Song(
                id: track.id, title: track.title, artist: track.artist, album: track.album,
                byteCount: track.byteCount, sha256: digest, descriptiveTags: track.descriptiveTags,
                credits: track.credits, metadataOverrides: track.metadataOverrides)
        }
        let favorites = songs.compactMap { catalog.favoriteIDs.contains($0.id) ? $0.id : nil }
        try self.init(
            Manifest(
                songs: songs, playlists: catalog.playlists,
                folders: catalog.folders, favorites: favorites, songOrder: songOrder))
    }

    private init(_ manifest: Manifest, version: Int = 4) throws {
        try Self.checkMinimumBudget(manifest, version: version)
        let ids = Set(manifest.songs.map(\.id))
        let favorites = Set(manifest.favorites)
        guard
            ids.count == manifest.songs.count,
            manifest.songs.allSatisfy({ song in
                song.byteCount > 0 && song.sha256.isSHA256Hex && (song.credits?.containsOnlyCredits ?? true)
                    && [song.title, song.artist, song.album].allSatisfy { $0.utf8.count <= 16 * 1024 }
            }),
            favorites.count == manifest.favorites.count, favorites.isSubset(of: ids),
            Set(manifest.playlists.map(\.id)).count == manifest.playlists.count,
            PlaylistFolder.isValidHierarchy(manifest.folders, playlists: manifest.playlists),
            Set(manifest.playlists.map { LibraryCatalog.nameKey($0.name) }).count == manifest.playlists.count,
            manifest.playlists.allSatisfy({ list in
                list.name.utf8.count <= 4096 && LibraryCatalog.isValidName(list.name)
                    && list.hasValidMembership(in: ids)
            })
        else { throw BackupError.invalid }
        // Distinct legacy IDs can refer to identical audio. Their digest must still describe one byte count.
        var sizeByDigest: [String: Int64] = [:]
        for song in manifest.songs {
            if let existing = sizeByDigest[song.sha256], existing != song.byteCount { throw BackupError.invalid }
            sizeByDigest[song.sha256] = song.byteCount
        }
        self.manifest = manifest
        self.version = version
    }

    /// Reject definitely oversized local manifests before JSONEncoder allocates their serialized form.
    /// This is a lower bound only: field names, commas and additional escaping can increase the exact size.
    private static func checkMinimumBudget(_ manifest: Manifest, version: Int) throws {
        var remaining = maxManifestBytes
        func charge(_ count: Int, each bytes: Int = 1) throws {
            guard count <= remaining / bytes else { throw BackupError.tooLarge }
            remaining -= count * bytes
        }
        // A quoted UUID needs 38 bytes, a quoted hexadecimal digest 66. The other nonoptional
        // song fields need at least six text quote bytes, one digit and two enclosing braces.
        try charge(manifest.songs.count, each: 38 + 66 + 6 + 1 + 2)
        try charge(manifest.favorites.count, each: 38)
        // Quoted playlist ID and name, array brackets and enclosing braces.
        try charge(manifest.playlists.count, each: 38 + 2 + 2 + 2)
        for song in manifest.songs {
            try Task.checkCancellation()
            try charge(song.title.utf8.count)
            try charge(song.artist.utf8.count)
            try charge(song.album.utf8.count)
            try charge(song.descriptiveTags?.genre?.utf8.count ?? 0)
            try charge(song.credits?.utf8Bytes ?? 0)
            try charge(song.metadataOverrides?.utf8Bytes ?? 0)
        }
        for folder in manifest.folders {
            try Task.checkCancellation()
            try charge(1, each: 38 + 2 + 2)
            try charge(folder.name.utf8.count)
            if folder.parentID != nil { try charge(1, each: 38) }
        }
        for playlist in manifest.playlists {
            try Task.checkCancellation()
            if playlist.folderID != nil { try charge(1, each: 38) }
            try charge(playlist.name.utf8.count)
            try charge(playlist.entries.count, each: version >= 3 ? 2 * 38 + 2 : 38)
        }
    }

    /// The app supplies CryptoKit SHA-256. Check the original bytes, not a re-serialization of JSON.
    public func encoded(checksum: (Data) -> String) throws -> Data {
        let exportVersion = version >= 4 ? 4 : 3
        try Self.checkMinimumBudget(manifest, version: exportVersion)
        let bytes = try JSONEncoder().encode(manifest)
        guard bytes.count <= Self.maxManifestBytes else { throw BackupError.tooLarge }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let encoded = try encoder.encode(Envelope(version: exportVersion, sha256: checksum(bytes), manifest: bytes))
        guard encoded.count <= Self.maxFileBytes else { throw BackupError.tooLarge }
        return encoded
    }

    public init(reading bytes: Data, checksum: (Data) -> String) throws {
        guard bytes.count <= Self.maxFileBytes else { throw BackupError.tooLarge }
        do {
            let sealed = try JSONDecoder().decode(Envelope.self, from: bytes)
            guard sealed.manifest.count <= Self.maxManifestBytes else { throw BackupError.tooLarge }
            guard sealed.sha256.isSHA256Hex, checksum(sealed.manifest) == sealed.sha256 else {
                throw BackupError.checksum
            }
            let manifest = try JSONDecoder().decode(Manifest.self, from: sealed.manifest, configuration: sealed.version)
            try self.init(manifest, version: sealed.version)
        } catch let error as BackupError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BackupError.invalid
        }
    }

    public struct Preview: Sendable {
        public let songCount: Int
        public let playlistCount: Int
        public let folderCount: Int
        public let favoriteCount: Int
        public let songOrder: SongOrder
        public let restoresTrackMetadata: Bool
        public let missing: [Song]
        fileprivate let baseline: LibraryCatalog
        fileprivate let restored: LibraryCatalog?

        /// Publish the result only after the existing atomic catalog writer succeeds.
        public func restore(replacing current: LibraryCatalog, in storage: LibraryStorage) throws -> LibraryCatalog {
            guard baseline == current else { throw BackupError.stale }
            guard let restored else { throw BackupError.missingOriginals }
            try storage.save(restored, replacing: current)
            return restored
        }
    }

    public func preview(in catalog: LibraryCatalog, fingerprint: (Track) throws -> Fingerprint?) throws -> Preview {
        let expectedIDs = Set(manifest.songs.map(\.id))
        let expectedHashes = Set(manifest.songs.map(\.sha256))
        let sizes = Set(manifest.songs.map(\.byteCount))
        var verified: [UUID: Fingerprint] = [:]
        var byDigest: [String: [UUID]] = [:]
        let localIDs = Set(catalog.tracks.map(\.id))
        for track in catalog.tracks {
            try Task.checkCancellation()
            let candidate = track.contentHash.map(expectedHashes.contains) ?? sizes.contains(track.byteCount)
            guard expectedIDs.contains(track.id) || candidate, let actual = try fingerprint(track) else { continue }
            guard actual.byteCount == track.byteCount, track.contentHash == nil || track.contentHash == actual.sha256
            else { throw BackupError.conflictingIdentity }
            verified[track.id] = actual
            byDigest[actual.sha256, default: []].append(track.id)
        }
        var mapping: [UUID: UUID] = [:]
        // Reserve every verified same-ID match before considering content-only matches. A later backup
        // record with that digest must not accidentally claim the same local occurrence.
        for song in manifest.songs where localIDs.contains(song.id) {
            try Task.checkCancellation()
            guard let actual = verified[song.id] else { continue }
            guard actual == (song.sha256, song.byteCount) else { throw BackupError.conflictingIdentity }
            mapping[song.id] = song.id
        }
        // Each candidate belongs to exactly one verified digest group, so only same-ID matches
        // need to be excluded before matching the disjoint remaining groups.
        let reserved = Set(mapping.values)
        let reimports = Dictionary(grouping: manifest.songs.filter { !localIDs.contains($0.id) }, by: \.sha256)
        for (digest, songs) in reimports {
            try Task.checkCancellation()
            let candidates = (byDigest[digest] ?? []).filter { !reserved.contains($0) }
            guard !candidates.isEmpty else { continue }
            // Duplicate legacy originals can only be restored through an unambiguous one-to-one match.
            // On a fresh installation duplicate detection may make it impossible to recreate old duplicates.
            guard songs.count == 1, candidates.count == 1, let song = songs.first, let localID = candidates.first
            else { throw BackupError.conflictingIdentity }
            if verified[localID]?.byteCount == song.byteCount {
                mapping[song.id] = localID
            }
        }
        let missing = manifest.songs.filter { mapping[$0.id] == nil }
        var restored: LibraryCatalog?
        if missing.isEmpty {
            let playlists = try manifest.playlists.map { list in
                let entries = try list.entries.map { entry in
                    guard let localID = mapping[entry.trackID] else { throw BackupError.invalid }
                    return PlaylistEntry(id: entry.id, trackID: localID)
                }
                return Playlist(id: list.id, name: list.name, entries: entries, folderID: list.folderID)
            }
            var candidate = catalog
            if version >= 4 {
                let matched = Dictionary(
                    uniqueKeysWithValues: manifest.songs.compactMap { song in
                        mapping[song.id].map { ($0, (song.metadataOverrides, song.descriptiveTags, song.credits)) }
                    })
                candidate.restoreTrackMetadata(matched)
            }
            candidate.restoreOrganization(
                playlists: playlists, folders: manifest.folders,
                favorites: Set(manifest.favorites.compactMap { mapping[$0] }),
                order: manifest.songOrder, formerTracks: version >= 4 ? catalog.tracks : [])
            restored = candidate
        }
        return Preview(
            songCount: manifest.songs.count, playlistCount: manifest.playlists.count,
            folderCount: manifest.folders.count,
            favoriteCount: manifest.favorites.count, songOrder: manifest.songOrder,
            restoresTrackMetadata: version >= 4, missing: missing,
            baseline: catalog, restored: restored)
    }
}

// Normal catalog decoding is forward-compatible. This separate, externally supplied format accepts
// only its declared fields, and checks collection lengths before allocating typed records.
private struct BackupField: CodingKey, ExpressibleByStringLiteral {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init(stringLiteral value: String) { self.init(stringValue: value) }
    init?(intValue: Int) { return nil }
}

extension Decoder {
    fileprivate func backupFields(_ required: Set<String>, optional: Set<String> = []) throws -> KeyedDecodingContainer<
        BackupField
    > {
        let fields = try container(keyedBy: BackupField.self)
        let keys = Set(fields.allKeys.map(\.stringValue))
        guard required.isSubset(of: keys), keys.subtracting(required).isSubset(of: optional) else {
            throw BackupError.invalid
        }
        return fields
    }
}

extension KeyedDecodingContainer where Key == BackupField {
    fileprivate func limitedList(_ key: Key, limit: Int) throws -> any UnkeyedDecodingContainer {
        let list = try nestedUnkeyedContainer(forKey: key)
        guard let count = list.count, count <= limit else { throw BackupError.tooLarge }
        return list
    }
}

extension LibraryBackup.Envelope {
    init(from decoder: Decoder) throws {
        version = try decoder.container(keyedBy: BackupField.self).decode(Int.self, forKey: "version")
        guard (1...4).contains(version) else { throw BackupError.version }
        let fields = try decoder.backupFields(["version", "sha256", "manifest"])
        sha256 = try fields.decode(String.self, forKey: "sha256")
        manifest = try fields.decode(Data.self, forKey: "manifest")
    }
}

extension LibraryBackup.Manifest {
    init(from decoder: Decoder, configuration version: Int) throws {
        var required: Set<String> = ["songs", "playlists", "favorites", "songOrder"]
        if version >= 2 { required.insert("folders") }
        let fields = try decoder.backupFields(required)
        if fields.contains("folders") {
            var folderItems = try fields.limitedList("folders", limit: PlaylistFolder.countLimit)
            var decoded: [PlaylistFolder] = []
            while !folderItems.isAtEnd {
                let item = try folderItems.superDecoder()
                let record = try item.backupFields(["id", "name"], optional: ["parentID"])
                if record.contains("parentID") { _ = try record.decode(UUID.self, forKey: "parentID") }
                decoded.append(try PlaylistFolder(from: item))
            }
            folders = decoded
        } else {
            folders = []
        }
        songOrder = try fields.decode(SongOrder.self, forKey: "songOrder")
        var list = try fields.limitedList("songs", limit: LibraryBackup.maxSongs)
        var records: [LibraryBackup.Song] = []
        while !list.isAtEnd {
            let item = try list.superDecoder()
            let record = try item.backupFields(
                ["id", "title", "artist", "album", "byteCount", "sha256"],
                optional: version >= 4 ? ["descriptiveTags", "credits", "metadataOverrides"] : [])
            if record.contains("descriptiveTags") {
                let tags = try record.superDecoder(forKey: "descriptiveTags")
                let fields = try tags.backupFields([], optional: ["genre", "releaseYear"])
                if fields.contains("genre") {
                    let genre = try fields.decode(String.self, forKey: "genre")
                    guard DescriptiveTags.genreName(genre) == genre else { throw BackupError.invalid }
                }
                if fields.contains("releaseYear") {
                    guard (1000...9999).contains(try fields.decode(Int.self, forKey: "releaseYear"))
                    else { throw BackupError.invalid }
                }
            }
            records.append(try LibraryBackup.Song(from: item))
        }
        songs = records
        _ = try fields.limitedList("favorites", limit: LibraryBackup.maxSongs)
        favorites = try fields.decode([UUID].self, forKey: "favorites")
        var groups = try fields.limitedList("playlists", limit: LibraryBackup.maxPlaylists)
        var decodedLists: [Playlist] = []
        while !groups.isAtEnd {
            let item = try groups.superDecoder()
            let membership: BackupField = version >= 3 ? "entries" : "trackIDs"
            let record = try item.backupFields(
                ["id", "name", membership.stringValue], optional: version == 1 ? [] : ["folderID"])
            let folderID = record.contains("folderID") ? try record.decode(UUID.self, forKey: "folderID") : nil
            if version >= 3 {
                var raw = try record.limitedList(membership, limit: LibraryBackup.maxManifestBytes / 78)
                var entries: [PlaylistEntry] = []
                while !raw.isAtEnd {
                    let entry = try raw.superDecoder()
                    _ = try entry.backupFields(["id", "trackID"])
                    entries.append(try PlaylistEntry(from: entry))
                }
                decodedLists.append(
                    Playlist(
                        id: try record.decode(UUID.self, forKey: "id"),
                        name: try record.decode(String.self, forKey: "name"),
                        entries: entries, folderID: folderID))
            } else {
                _ = try record.limitedList(membership, limit: LibraryBackup.maxSongs)
                decodedLists.append(try LegacyPlaylist(from: item).migrated)
            }
        }
        playlists = decodedLists
    }
}
