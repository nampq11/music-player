import Foundation
import PlayerCore

enum PlaylistFiles {
    struct Preview: Sendable {
        let document: PlaylistInterchange
        let matches: [PlaylistInterchange.Match]
        let tracks: [Track]
    }

    @concurrent
    static func read(_ source: URL) async throws -> PlaylistInterchange {
        let fileExtension = source.pathExtension.lowercased()
        guard ["m3u", "m3u8", "json"].contains(fileExtension) else { throw PlaylistInterchangeError.invalid }
        let bytes: Data
        do {
            bytes = try SelectedFileRead.read(source, maximumBytes: PlaylistInterchange.maxBytes)
        } catch SelectedFileError.tooLarge {
            throw PlaylistInterchangeError.tooLarge
        } catch SelectedFileError.invalid {
            throw PlaylistInterchangeError.invalid
        }
        switch fileExtension {
        case "m3u", "m3u8":
            return try PlaylistInterchange(
                m3u: bytes, name: source.deletingPathExtension().lastPathComponent,
                allowLegacyEncoding: fileExtension == "m3u")
        case "json": return try PlaylistInterchange(manifest: bytes)
        default: throw PlaylistInterchangeError.invalid
        }
    }

    @concurrent
    static func preview(
        _ document: PlaylistInterchange, tracks: [Track], storage: LibraryStorage, folder: URL? = nil
    ) async throws -> Preview {
        let readable = try readableTracks(tracks, storage: storage)
        let wanted = Set(document.entries.compactMap { $0.identity?.fingerprint })
        var folderFingerprints: [Data: PlaylistInterchange.Fingerprint]?
        if let folder {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            try requireFolder(folder)
            let sizes = Set(readable.map(\.byteCount))
            var found: [Data: PlaylistInterchange.Fingerprint] = [:]
            for pathBytes in Set(document.entries.compactMap(\.relativePath).map { Data($0.utf8) }) {
                let path = String(decoding: pathBytes, as: UTF8.self)
                try Task.checkCancellation()
                let file = path.split(separator: "/").reduce(folder) { $0.appendingPathComponent(String($1)) }
                if let fingerprint = try selectedFingerprint(ImportSource(file, folder: folder), sizes: sizes) {
                    found[pathBytes] = fingerprint
                }
            }
            folderFingerprints = found
        }
        let targets = wanted.union(folderFingerprints?.values.map { $0 } ?? [])
        // Only hash candidates with the needed size/digest, including legacy records with no saved digest.
        let sizes = Set(targets.map(\.byteCount))
        var verified: [UUID: PlaylistInterchange.Fingerprint] = [:]
        for track in readable where sizes.contains(track.byteCount) {
            try Task.checkCancellation()
            if let saved = track.contentHash,
                !targets.contains(.init(sha256: saved, byteCount: track.byteCount))
            {
                continue
            }
            if let fingerprint = try ownedFingerprint(track, storage: storage), targets.contains(fingerprint) {
                verified[track.id] = fingerprint
            }
        }
        return Preview(
            document: document,
            matches: document.matches(tracks: readable, fingerprints: verified, folderFingerprints: folderFingerprints),
            tracks: readable)
    }

    @concurrent
    static func exportManifest(playlist: Playlist, tracks: [Track], storage: LibraryStorage) async throws -> Data {
        let fingerprints = try playlistFingerprints(playlist, tracks: tracks, storage: storage)
        return try PlaylistInterchange.encodeManifest(playlist: playlist, tracks: tracks, fingerprints: fingerprints)
    }

    @concurrent
    static func exportM3U(
        playlist: Playlist, tracks: [Track], storage: LibraryStorage, folder: URL
    ) async throws -> URL {
        let fingerprints = try playlistFingerprints(playlist, tracks: tracks, storage: storage)
        let targets = Set(fingerprints.values)
        let sizes = Set(targets.map(\.byteCount))
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        try requireFolder(folder)
        var selection = ImportSelection()
        selection.scan(folder)
        try Task.checkCancellation()
        guard !selection.limitReached else { throw PlaylistInterchangeError.tooLarge }
        // No media is imported; only matching regular files inside the explicitly granted folder are read.
        var paths: [PlaylistInterchange.Fingerprint: [String]] = [:]
        for source in selection.files {
            try Task.checkCancellation()
            guard let fingerprint = try selectedFingerprint(source, sizes: sizes), targets.contains(fingerprint),
                let path = relativePath(source.url, in: folder)
            else { continue }
            paths[fingerprint, default: []].append(path)
        }
        let orderedPaths = try playlist.entries.map { entry -> String in
            guard let fingerprint = fingerprints[entry.trackID], let matches = paths[fingerprint], !matches.isEmpty
            else { throw PlaylistInterchangeError.missingMedia }
            guard matches.count == 1 else { throw PlaylistInterchangeError.ambiguousMedia }
            return matches[0]
        }
        try Task.checkCancellation()
        // Coordinate the destination directory; a provider must not redirect writing to an unrelated root.
        var coordinationError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordinationError) { writable in
            result = Result {
                try requireFolder(writable)
                if writable.path != folder.path {
                    var relationship = FileManager.URLRelationship.other
                    try FileManager.default.getRelationship(&relationship, ofDirectoryAt: folder, toItemAt: writable)
                    guard relationship == .same else { throw PlaylistInterchangeError.invalid }
                }
                return try PlaylistInterchange.writeM3U(paths: orderedPaths, named: playlist.name, in: writable)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw PlaylistInterchangeError.invalid }
        return try result.get()
    }

    private static func readableTracks(_ tracks: [Track], storage: LibraryStorage) throws -> [Track] {
        var readable: [Track] = []
        for track in tracks {
            try Task.checkCancellation()
            if let url = storage.readableAudioURL(for: track),
                (try? ImportSource(url, folder: storage.root).validateFile(at: url)) != nil
            {
                readable.append(track)
            }
        }
        return readable
    }

    private static func ownedFingerprint(_ track: Track, storage: LibraryStorage) throws
        -> PlaylistInterchange.Fingerprint?
    {
        guard let url = storage.readableAudioURL(for: track) else { return nil }
        let source = ImportSource(url, folder: storage.root)
        guard let fingerprint = try selectedFingerprint(source, sizes: [track.byteCount]),
            track.contentHash.map({ $0 == fingerprint.sha256 }) ?? true
        else { return nil }
        return fingerprint
    }

    private static func playlistFingerprints(
        _ playlist: Playlist, tracks: [Track], storage: LibraryStorage
    ) throws -> [UUID: PlaylistInterchange.Fingerprint] {
        guard !playlist.entries.isEmpty, playlist.entries.count <= PlaylistInterchange.maxEntries else {
            throw PlaylistInterchangeError.tooLarge
        }
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var result: [UUID: PlaylistInterchange.Fingerprint] = [:]
        for id in Set(playlist.trackIDs) {
            try Task.checkCancellation()
            guard let track = byID[id], let fingerprint = try ownedFingerprint(track, storage: storage) else {
                throw PlaylistInterchangeError.missingMedia
            }
            result[id] = fingerprint
        }
        return result
    }

    private static func selectedFingerprint(_ source: ImportSource, sizes: Set<Int64>) throws
        -> PlaylistInterchange.Fingerprint?
    {
        try Task.checkCancellation()
        // Reject unsafe and irrelevant candidates before coordination. The same checks apply after coordination.
        guard (try? source.validateFile(at: source.url)) != nil,
            let size = try? source.url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            sizes.contains(Int64(size))
        else { return nil }
        var error: NSError?
        var result: Result<PlaylistInterchange.Fingerprint?, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source.url, options: [], error: &error) { readable in
            result = Result {
                try source.validateFile(at: readable)
                let (sha256, byteCount) = try AudioImport.fingerprint(readable, maximumBytes: Int64(size))
                guard sizes.contains(byteCount), byteCount == Int64(size) else { return nil }
                return .init(sha256: sha256, byteCount: byteCount)
            }
        }
        try Task.checkCancellation()
        guard error == nil, let result else { return nil }
        do { return try result.get() } catch is CancellationError { throw CancellationError() } catch { return nil }
    }

    private static func requireFolder(_ folder: URL) throws {
        let values = try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard folder.isFileURL, ImportSource.hasSafePath(folder), values.isDirectory == true,
            values.isSymbolicLink == false
        else { throw PlaylistInterchangeError.invalid }
    }

    private static func relativePath(_ url: URL, in folder: URL) -> String? {
        let parts = url.pathComponents
        let root = folder.pathComponents
        guard parts.count > root.count, parts.starts(with: root, by: { $0.utf8.elementsEqual($1.utf8) }) else {
            return nil
        }
        let raw = parts.dropFirst(root.count).joined(separator: "/")
        return PlaylistInterchange.safeRelativePath(raw) == raw ? raw : nil
    }
}
