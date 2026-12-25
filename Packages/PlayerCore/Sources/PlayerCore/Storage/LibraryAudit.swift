import Foundation

public enum LibraryAuditStatus: String, CaseIterable, Sendable {
    case sizeMatched = "Size matched"
    case digestVerified = "Digest verified"
    case legacyUnverified = "No saved digest"
    case missing = "Missing"
    case invalid = "Unreadable or unsafe"
    case sizeChanged = "Size changed"
    case digestMismatch = "Digest mismatch"

    public var isHealthy: Bool { self == .sizeMatched || self == .digestVerified }
}

public struct LibraryAuditReport: Sendable {
    public struct Song: Identifiable, Sendable {
        public let id: UUID
        public let title: String
        public let artist: String
        public let status: LibraryAuditStatus
    }

    public struct UnindexedFile: Identifiable, Sendable {
        public enum Kind: String, Sendable {
            case audio = "Audio"
            case artwork = "Artwork"
            case lyrics = "Lyrics"
        }

        public let kind: Kind
        public let name: String
        public let isRegular: Bool
        public var id: String { kind.rawValue + "/" + name }
    }

    public let songs: [Song]
    public let unindexed: [UnindexedFile]
    public let verifiedContent: Bool
}

extension LibraryStorage {
    public typealias AuditFingerprint = @Sendable (URL, Int64) throws -> (sha256: String, byteCount: Int64)

    /// Read-only and explicitly invoked. The nil fingerprint path never reads audio contents.
    @concurrent
    public func audit(
        tracks: [Track], fingerprint: AuditFingerprint? = nil,
        progress: @MainActor @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> LibraryAuditReport {
        try Task.checkCancellation()
        guard try catalogStore.auditCatalog().tracks == tracks else { throw CatalogError.staleAudit }
        try Self.requireDirectory(root)
        try Self.requireDirectory(music)
        var songs: [LibraryAuditReport.Song] = []
        songs.reserveCapacity(tracks.count)
        for (index, track) in tracks.enumerated() {
            try Task.checkCancellation()
            let status = try auditSong(track, fingerprint: fingerprint)
            songs.append(.init(id: track.id, title: track.title, artist: track.artist, status: status))
            // Frequent updates on thousands of small files would contend with the UI actor.
            if (index + 1).isMultiple(of: 32) || index + 1 == tracks.count {
                await progress(index + 1, tracks.count)
            }
        }
        let unindexed = try auditUnindexed(tracks)
        try Task.checkCancellation()
        guard try catalogStore.auditTracks() == tracks else { throw CatalogError.staleAudit }
        return LibraryAuditReport(songs: songs, unindexed: unindexed, verifiedContent: fingerprint != nil)
    }

    private func auditSong(_ track: Track, fingerprint: AuditFingerprint?) throws -> LibraryAuditStatus {
        guard let url = audioURL(for: track) else { return .invalid }
        do {
            // The direct library directory is never substituted by an externally selected path.
            try Self.requireDirectory(music)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard let bytes = Self.regularSize(values), FileManager.default.isReadableFile(atPath: url.path)
            else { return .invalid }
            guard bytes == track.byteCount else { return .sizeChanged }
            guard let expected = track.contentHash else { return .legacyUnverified }
            guard let fingerprint else { return .sizeMatched }
            let checked = try fingerprint(url, bytes)
            try Task.checkCancellation()
            let current = try URL(fileURLWithPath: url.path).resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard let currentBytes = Self.regularSize(current) else { return .invalid }
            guard checked.byteCount == bytes, currentBytes == bytes else { return .sizeChanged }
            return checked.sha256 == expected ? .digestVerified : .digestMismatch
        } catch is CancellationError {
            throw CancellationError()
        } catch let error where error.isMissingFile {
            return .missing
        } catch {
            // A bounded hash can stop early if the file grew during the read.
            let current = try? URL(fileURLWithPath: url.path).resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if let size = current.flatMap(Self.regularSize), size != track.byteCount { return .sizeChanged }
            return .invalid
        }
    }

    private func auditUnindexed(_ tracks: [Track]) throws -> [LibraryAuditReport.UnindexedFile] {
        let locations: [(URL, LibraryAuditReport.UnindexedFile.Kind, Set<String>, String?)] = [
            (music, .audio, Set(tracks.map(\.fileName)), nil),
            (artwork, .artwork, Set(tracks.map { "\($0.id.uuidString).jpg" }), "jpg"),
            (
                root.appendingPathComponent("Lyrics", isDirectory: true), .lyrics,
                Set(tracks.map { "\($0.id.uuidString).lrc" }), "lrc"
            ),
        ]
        var items: [LibraryAuditReport.UnindexedFile] = []
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        for (directory, kind, indexed, ext) in locations {
            try Task.checkCancellation()
            do { try Self.requireDirectory(directory) } catch let error where kind == .lyrics && error.isMissingFile {
                continue
            }
            for url in try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))
            {
                try Task.checkCancellation()
                let name = url.lastPathComponent
                guard !indexed.contains(name), Self.hasUUIDFileName(name, extension: ext) else { continue }
                let values = try? url.resourceValues(forKeys: keys)
                items.append(.init(kind: kind, name: name, isRegular: values.flatMap(Self.regularSize) != nil))
            }
        }
        return items.sorted { $0.id < $1.id }
    }
}
