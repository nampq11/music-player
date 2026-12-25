import Foundation

public enum PlaylistInterchangeError: LocalizedError, Equatable {
    case invalid, tooLarge, missingMedia, ambiguousMedia, destinationExists, libraryChanged

    public var errorDescription: String? {
        switch self {
        case .invalid: "This playlist file is invalid or unsupported."
        case .tooLarge: "This playlist exceeds the supported entry or file size limit."
        case .missingMedia: "Some songs have no matching accessible copy. Import the missing originals first."
        case .ambiguousMedia: "More than one file matches a song. Choose a folder with one matching copy."
        case .destinationExists: "A playlist with this filename already exists in the selected folder."
        case .libraryChanged: "The library changed. Review the playlist again."
        }
    }
}

/// Interchange contains references and descriptive labels, never audio or authorization to open a file.
public struct PlaylistInterchange: Sendable {
    public static let maxBytes = 4 * 1024 * 1024
    public static let maxEntries = 10_000
    private static let maxLineBytes = 4096

    public struct Fingerprint: Codable, Equatable, Hashable, Sendable {
        public let sha256: String
        public let byteCount: Int64

        public init(sha256: String, byteCount: Int64) {
            self.sha256 = sha256
            self.byteCount = byteCount
        }

        fileprivate var valid: Bool { sha256.isSHA256Hex && byteCount > 0 }
    }

    public struct Identity: Codable, Equatable, Sendable {
        public let trackID: UUID
        public let fingerprint: Fingerprint
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: Int
        public let label: String
        public let relativePath: String?
        public let identity: Identity?
    }

    public enum Match: Equatable, Sendable {
        case matched(UUID)
        case missing, ambiguous, unsupported

        public var trackID: UUID? {
            if case .matched(let id) = self { return id }
            return nil
        }
    }

    public let name: String
    public let entries: [Entry]

    /// Backslashes in Windows-style relative references are separators. No URI decoding is performed.
    public static func safeRelativePath(_ input: String) -> String? {
        guard !input.isEmpty, input.utf8.count <= maxLineBytes, !input.hasPrefix("#"),
            input.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil, !input.contains(":")
        else { return nil }
        let normalized = input.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.hasPrefix("/") else { return nil }
        var parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
        if parts.first == "." { parts.removeFirst() }
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let path = parts.joined(separator: "/")
        guard ImportSource(URL(fileURLWithPath: path)).hasSupportedExtension else { return nil }
        return path
    }

    public init(m3u bytes: Data, name: String, allowLegacyEncoding: Bool) throws {
        guard !bytes.isEmpty, bytes.count <= Self.maxBytes else { throw PlaylistInterchangeError.tooLarge }
        let text: String?
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            text = String(data: bytes, encoding: .utf16)
        } else if let utf8 = String(data: bytes, encoding: .utf8) {
            text = utf8
        } else if allowLegacyEncoding {
            text = String(data: bytes, encoding: .windowsCP1252) ?? String(data: bytes, encoding: .isoLatin1)
        } else {
            text = nil
        }
        guard let text else { throw PlaylistInterchangeError.invalid }
        var entries: [Entry] = []
        var hint: String?
        let content = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var lineCount = 0
        for raw in content.split(maxSplits: Self.maxEntries * 4, whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            lineCount += 1
            guard lineCount <= Self.maxEntries * 4, raw.utf8.count <= Self.maxLineBytes else {
                throw PlaylistInterchangeError.tooLarge
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let line = trimmed.hasPrefix("#") ? trimmed : String(raw)
            if line.hasPrefix("#") {
                // HLS is a stream description, not a local music playlist.
                guard !line.uppercased().hasPrefix("#EXT-X-") else { throw PlaylistInterchangeError.invalid }
                if line.uppercased().hasPrefix("#EXTINF:"), let comma = line.firstIndex(of: ",") {
                    let label = Self.displayLabel(String(line[line.index(after: comma)...]))
                    hint = label.isEmpty ? nil : label
                }
                continue
            }
            guard entries.count < Self.maxEntries else { throw PlaylistInterchangeError.tooLarge }
            let path = Self.safeRelativePath(line)
            let label =
                hint ?? Self.displayLabel(path?.split(separator: "/").last.map(String.init) ?? "Unsupported reference")
            entries.append(Entry(id: entries.count, label: label, relativePath: path, identity: nil))
            hint = nil
        }
        guard !entries.isEmpty else { throw PlaylistInterchangeError.invalid }
        self.name = Self.suggestedName(name)
        self.entries = entries
    }

    private struct Manifest: Codable {
        let version: Int
        let name: String
        let entries: [ManifestEntry]
    }

    private struct ManifestEntry: Codable {
        let occurrenceID: UUID
        let identity: Identity
        let label: String
    }

    public init(manifest bytes: Data) throws {
        guard !bytes.isEmpty, bytes.count <= Self.maxBytes else { throw PlaylistInterchangeError.tooLarge }
        let decoded: Manifest
        do { decoded = try JSONDecoder().decode(Manifest.self, from: bytes) } catch {
            throw PlaylistInterchangeError.invalid
        }
        guard decoded.version == 1, LibraryCatalog.isValidName(decoded.name),
            decoded.name.utf8.count <= Self.maxLineBytes, !decoded.entries.isEmpty,
            decoded.entries.count <= Self.maxEntries,
            Set(decoded.entries.map(\.occurrenceID)).count == decoded.entries.count,
            decoded.entries.allSatisfy({ $0.identity.fingerprint.valid && $0.label.utf8.count <= Self.maxLineBytes })
        else { throw PlaylistInterchangeError.invalid }
        var identities: [UUID: Fingerprint] = [:]
        for entry in decoded.entries {
            guard identities[entry.identity.trackID].map({ $0 == entry.identity.fingerprint }) ?? true else {
                throw PlaylistInterchangeError.invalid
            }
            identities[entry.identity.trackID] = entry.identity.fingerprint
        }
        name = decoded.name
        entries = decoded.entries.enumerated().map {
            Entry(
                id: $0.offset, label: Self.displayLabel($0.element.label), relativePath: nil,
                identity: $0.element.identity)
        }
    }

    /// Import makes a new playlist; occurrence IDs in the manifest prove distinct ordered rows, not a request to overwrite.
    public static func encodeManifest(
        playlist: Playlist, tracks: [Track], fingerprints: [UUID: Fingerprint]
    ) throws -> Data {
        guard !playlist.entries.isEmpty, playlist.entries.count <= maxEntries, playlist.name.utf8.count <= maxLineBytes
        else {
            throw PlaylistInterchangeError.tooLarge
        }
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let entries = try playlist.entries.map { entry in
            try Task.checkCancellation()
            guard let track = byID[entry.trackID],
                let fingerprint = fingerprints[entry.trackID], fingerprint.valid,
                fingerprint.byteCount == track.byteCount
            else { throw PlaylistInterchangeError.missingMedia }
            return ManifestEntry(
                occurrenceID: entry.id, identity: Identity(trackID: entry.trackID, fingerprint: fingerprint),
                label: displayLabel("\(track.title) — \(track.artist)"))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(Manifest(version: 1, name: playlist.name, entries: entries))
        guard bytes.count <= maxBytes else { throw PlaylistInterchangeError.tooLarge }
        return bytes
    }

    /// Index existing records only. A selected folder supplies verified fingerprints, not additional catalog entries.
    public func matches(
        tracks: [Track], fingerprints: [UUID: Fingerprint], folderFingerprints: [Data: Fingerprint]? = nil
    ) -> [Match] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let byFingerprint = Dictionary(
            grouping: tracks.compactMap { track in
                fingerprints[track.id].map { (track.id, $0) }
            }, by: { $0.1 })
        func matching(_ fingerprint: Fingerprint) -> Match {
            let candidates = byFingerprint[fingerprint] ?? []
            switch candidates.count {
            case 0: return .missing
            case 1: return .matched(candidates[0].0)
            default: return .ambiguous
            }
        }
        return entries.map { entry in
            if let identity = entry.identity {
                if byID[identity.trackID] != nil {
                    return fingerprints[identity.trackID] == identity.fingerprint
                        ? .matched(identity.trackID) : .ambiguous
                }
                return matching(identity.fingerprint)
            }
            guard let path = entry.relativePath else { return .unsupported }
            if let folderFingerprints {
                return folderFingerprints[Data(path.utf8)].map(matching) ?? .missing
            }
            // A bare owned filename can identify an existing record; arbitrary source paths and tag text cannot.
            guard !path.contains("/"), let dot = path.lastIndex(of: "."),
                let id = UUID(uuidString: String(path[..<dot])), let track = byID[id], track.hasOwnedFileName,
                track.fileName.utf8.elementsEqual(path.utf8)
            else { return .missing }
            return .matched(id)
        }
    }

    public static func encodeM3U(paths: [String]) throws -> Data {
        guard !paths.isEmpty, paths.count <= maxEntries else { throw PlaylistInterchangeError.tooLarge }
        var byteCount = "#EXTM3U\n".utf8.count
        for path in paths {
            guard safeRelativePath(path) == path else { throw PlaylistInterchangeError.invalid }
            byteCount += path.utf8.count + 1
            guard byteCount <= maxBytes else { throw PlaylistInterchangeError.tooLarge }
        }
        return Data(("#EXTM3U\n" + paths.joined(separator: "\n") + "\n").utf8)
    }

    /// Move one complete, job-owned staged file into a new destination. Existing files are never overwritten.
    public static func writeM3U(paths: [String], named name: String, in folder: URL) throws -> URL {
        let bytes = try encodeM3U(paths: paths)
        try Task.checkCancellation()
        let info = try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isFileURL, info.isDirectory == true, info.isSymbolicLink == false,
            ImportSource.hasSafePath(folder)
        else { throw PlaylistInterchangeError.invalid }
        let safeName = String(displayLabel(name).prefix(50)).map { character in
            character == "/" || character == "\\" || character == ":" ? "_" : character
        }
        let name = String(safeName).trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "Fermata " + (name.isEmpty ? "Playlist" : name) + ".m3u8"
        let destination = folder.appendingPathComponent(filename)
        let stage = folder.appendingPathComponent(".fermata-" + UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else { throw PlaylistInterchangeError.destinationExists }
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        let temporary = stage.appendingPathComponent("playlist.m3u8")
        try bytes.write(to: temporary, options: .withoutOverwriting)
        try ImportSource(temporary, folder: folder).validateFile(at: temporary)
        try Task.checkCancellation()
        // Same-folder rename; moveItem refuses an existing destination, including a late collision.
        try files.moveItem(at: temporary, to: destination)
        return destination
    }

    private static func displayLabel(_ text: String) -> String {
        let unsafeCharacters = CharacterSet.controlCharacters.union(.newlines)
        let clean = text.unicodeScalars.filter { !unsafeCharacters.contains($0) }
        return String(decoding: String(String.UnicodeScalarView(clean)).utf8.prefix(240), as: UTF8.self)
    }

    private static func suggestedName(_ name: String) -> String {
        let clean = String(displayLabel(name).prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
        return LibraryCatalog.isValidName(clean) ? clean : "Imported Playlist"
    }
}
