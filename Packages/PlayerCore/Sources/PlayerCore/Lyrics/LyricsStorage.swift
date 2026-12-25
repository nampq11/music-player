import Foundation

extension LibraryStorage {
    /// Optional sidecars have no catalog path; existing libraries need no schema migration.
    public var lyricsDirectory: URL { root.appendingPathComponent("Lyrics", isDirectory: true) }

    public func lyricsURL(for id: UUID) -> URL { lyricsDirectory.appendingPathComponent("\(id.uuidString).lrc") }

    public func loadLyrics(for id: UUID) throws -> LyricsDocument? {
        do {
            try validateLyricsDirectory()
            return try Self.readLyrics(at: lyricsURL(for: id))
        } catch let error where error.isMissingFile {
            return nil
        }
    }

    /// Read only bounded regular, non-symlink files. Limit the read itself as well as the initial size check.
    public static func readLyrics(at url: URL) throws -> LyricsDocument {
        guard url.isFileURL else { throw LyricsError.unsafeFile }
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
            let size = values.fileSize
        else { throw LyricsError.unsafeFile }
        guard size <= LyricsDocument.maxBytes else { throw LyricsError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: LyricsDocument.maxBytes + 1 - data.count), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= LyricsDocument.maxBytes else { throw LyricsError.tooLarge }
        }
        return try LyricsDocument(data: data)
    }

    /// Save exactly the validated selected file, never the picker URL or a modified audio asset.
    public func saveLyrics(_ document: LyricsDocument, for id: UUID) throws {
        do {
            try validateLyricsDirectory()
        } catch let error where error.isMissingFile {
            try FileManager.default.createDirectory(at: lyricsDirectory, withIntermediateDirectories: false)
            try validateLyricsDirectory()
        }
        let url = lyricsURL(for: id)
        do {
            try validateLyricsFile(url)
        } catch let error where error.isMissingFile {
            // A first association has no previous sidecar.
        }
        #if os(iOS)
            try document.originalBytes.write(to: url, options: [.atomic, .completeFileProtection])
        #else
            try document.originalBytes.write(to: url, options: .atomic)
        #endif
    }

    public func removeLyrics(for id: UUID) throws {
        do {
            try validateLyricsDirectory()
            let url = lyricsURL(for: id)
            try validateLyricsFile(url)
            try FileManager.default.removeItem(at: url)
        } catch let error where error.isMissingFile {
            return
        }
    }

    private func validateLyricsDirectory() throws {
        for directory in [root, lyricsDirectory] {
            // Construct a fresh URL rather than depending on earlier cached resource values.
            let values = try URL(fileURLWithPath: directory.path).resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ])
            guard values.isDirectory == true, values.isSymbolicLink == false else { throw LyricsError.unsafeFile }
        }
    }

    private func validateLyricsFile(_ url: URL) throws {
        let values = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else { throw LyricsError.unsafeFile }
    }
}
