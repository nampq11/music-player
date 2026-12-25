import Foundation

#if os(Linux)
    import Glibc
#else
    import Darwin
#endif

/// All persistent paths are derived from the sandbox root and identifiers allocated by the app.
public struct LibraryStorage: Sendable {
    public let root: URL
    public var music: URL { root.appendingPathComponent("Music", isDirectory: true) }
    public var artwork: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    private let catalogStore: SQLiteCatalog
    public var index: URL { catalogStore.index }

    /// Resolve only a trusted, system-provided existing directory, before deriving any owned child paths.
    /// Foundation may strip Darwin's /private prefix, reintroducing the /var symlink for SQLite NOFOLLOW.
    public static func canonicalSystemDirectory(_ base: URL) throws -> URL {
        guard base.isFileURL else { throw CatalogError.invalidIndex }
        let resolved = base.withUnsafeFileSystemRepresentation { path -> UnsafeMutablePointer<CChar>? in
            guard let path else { return nil }
            return realpath(path, nil)
        }
        guard let resolved else { throw CatalogError.storageUnavailable }
        defer { free(resolved) }
        let canonical = URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil)
        try requireDirectory(canonical)
        return canonical
    }

    public init(at root: URL) throws {
        guard root.isFileURL else { throw CatalogError.invalidIndex }
        self.root = root
        let music = root.appendingPathComponent("Music", isDirectory: true)
        let artwork = root.appendingPathComponent("Artwork", isDirectory: true)
        for directory in [root, music, artwork] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.requireDirectory(directory)
        }
        catalogStore = try SQLiteCatalog(root: root)
    }

    public func load() throws -> LibraryCatalog {
        var catalog = try catalogStore.load()
        if catalog.activeListeningEventID != nil, let progress = loadListeningProgress() {
            catalog.applyListeningProgress(progress)
        }
        return catalog
    }

    public func save(_ catalog: LibraryCatalog, replacing previous: LibraryCatalog? = nil) throws {
        try catalogStore.save(catalog, replacing: previous)
    }

    /// Persist the whole confirmed selection in a single transaction before any caller may unlink files.
    public func commitRemoval(_ ids: Set<UUID>, from catalog: LibraryCatalog) throws
        -> (catalog: LibraryCatalog, removed: [Track])
    {
        var updated = catalog
        let removed = updated.removeTracks(ids)
        if !removed.isEmpty { try saveRemovingListening(updated, replacing: catalog) }
        return (updated, removed)
    }

    public func audioURL(for track: Track) -> URL? {
        guard track.hasOwnedFileName else { return nil }
        return music.appendingPathComponent(track.fileName)
    }

    public func readableAudioURL(for track: Track) -> URL? {
        guard let url = audioURL(for: track),
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
            values.isRegularFile == true, values.isSymbolicLink != true
        else { return nil }
        return url
    }

    /// Old imports have no digest. Collect every byte-identical legacy identity in this snapshot;
    /// the catalog owner will intersect these matches with the live catalog after the async read.
    @concurrent
    public func matchingLegacyTracks(for candidate: Track, among tracks: [Track]) async throws -> Set<UUID> {
        guard let candidateFile = readableAudioURL(for: candidate) else { return [] }
        var matches = Set<UUID>()
        for track in tracks {
            try Task.checkCancellation()
            guard track.contentHash == nil, track.byteCount == candidate.byteCount,
                let file = readableAudioURL(for: track)
            else { continue }
            if FileManager.default.contentsEqual(atPath: file.path, andPath: candidateFile.path) {
                matches.insert(track.id)
            }
        }
        return matches
    }

    public func artworkURL(for id: UUID) -> URL { artwork.appendingPathComponent("\(id.uuidString).jpg") }

    /// Generated artwork is read back only while it remains a bounded, regular local file.
    public static func artworkData(at url: URL, maxBytes: Int = 2 * 1024 * 1024) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, size <= maxBytes
        else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Call only for a newly staged track or after its removal from the index was committed.
    public func discard(_ track: Track) throws {
        guard let original = audioURL(for: track) else { throw CatalogError.invalidIndex }
        try Self.requireDirectory(root)
        var firstFailure: (any Error)?
        for (directory, file) in [(music, original), (artwork, artworkURL(for: track.id))] {
            do {
                try Self.requireDirectory(directory)
                try Self.removeRegularFileIfPresent(file)
            } catch {
                if firstFailure == nil { firstFailure = error }
            }
        }
        do { try removeLyrics(for: track.id) } catch { if firstFailure == nil { firstFailure = error } }
        if let firstFailure { throw firstFailure }
    }

    /// Once committed, attempt every removed track even if another path was blocked.
    @concurrent
    public func discardRemovedTracks(_ tracks: [Track]) async -> Int {
        var failed = 0
        for track in tracks {
            do { try discard(track) } catch { failed += 1 }
        }
        return failed
    }

    static func requireDirectory(_ url: URL) throws {
        // A URL can cache metadata; re-check the current path rather than its earlier resource values.
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else { throw CatalogError.invalidIndex }
    }

    static func regularFilePresent(_ url: URL) throws -> Bool {
        do {
            let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ])
            guard values.isRegularFile == true, values.isSymbolicLink == false else { throw CatalogError.invalidIndex }
            return true
        } catch let error where error.isMissingFile { return false }
    }

    static func removeRegularFileIfPresent(_ url: URL) throws {
        do {
            guard try regularFilePresent(url) else { return }
            try FileManager.default.removeItem(at: url)
        } catch let error where error.isMissingFile { return }
    }

    /// Used inside the Files provider's coordinated read. Copy, never move or transcode.
    public func copyOriginal(at source: URL, to id: UUID, fileExtension: String) throws -> URL {
        guard source.isFileURL, !fileExtension.isEmpty, fileExtension.utf8.isLowercaseAlphanumeric
        else { throw CatalogError.invalidIndex }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CatalogError.invalidIndex }
        let destination = music.appendingPathComponent("\(id.uuidString).\(fileExtension)")
        // A provider may fail after writing part of a large file. Own a unique staging
        // directory before copying so cleanup never touches an existing destination.
        let staging = music.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        let stagedFile = staging.appendingPathComponent("original")
        try Task.checkCancellation()
        try FileManager.default.copyItem(at: source, to: stagedFile)
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: stagedFile, to: destination)
        return destination
    }
}

extension Error {
    /// Either "no such file" code, depending on which call first noticed the absence.
    var isMissingFile: Bool {
        guard let error = self as? CocoaError else { return false }
        return error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
    }
}
