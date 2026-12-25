import Foundation

/// All persistent paths are derived from the sandbox root and identifiers allocated by the app.
public struct LibraryStorage: Sendable {
    public let root: URL
    public var music: URL { root.appendingPathComponent("Music", isDirectory: true) }
    public var artwork: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    public var index: URL { root.appendingPathComponent("library.json") }

    public init(at root: URL) throws {
        guard root.isFileURL else { throw CatalogError.invalidIndex }
        self.root = root
        for directory in [root, music, artwork] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let values = try directory.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw CatalogError.invalidIndex }
        }
    }

    public func load() throws -> LibraryCatalog {
        do {
            let values = try index.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else { throw CatalogError.invalidIndex }
            return try JSONDecoder().decode(LibraryCatalog.self, from: Data(contentsOf: index))
        } catch let error where error.isMissingFile {
            return LibraryCatalog()
        }
    }

    public func save(_ catalog: LibraryCatalog) throws {
        try JSONEncoder().encode(catalog).write(to: index, options: .atomic)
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
        // Attempt every owned file, even if one cannot be safely removed.
        var firstFailure: Error?
        for url in [original, artworkURL(for: track.id)] {
            do { try Self.removeRegularFileIfPresent(url) } catch { if firstFailure == nil { firstFailure = error } }
        }
        do { try removeLyrics(for: track.id) } catch { if firstFailure == nil { firstFailure = error } }
        if let firstFailure { throw firstFailure }
    }

    private static func removeRegularFileIfPresent(_ url: URL) throws {
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CatalogError.invalidIndex }
            try FileManager.default.removeItem(at: url)
        } catch let error where error.isMissingFile {
            return
        }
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
        try FileManager.default.copyItem(at: source, to: stagedFile)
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
