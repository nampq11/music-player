import Foundation

/// Logical sizes of recognized regular files, not disk allocation or an estimate of reclaimable space.
public struct LibraryStorageUsage: Sendable {
    public fileprivate(set) var audioBytes: Int64 = 0
    public fileprivate(set) var artworkBytes: Int64 = 0
    public fileprivate(set) var lyricsBytes: Int64 = 0
    public fileprivate(set) var catalogBytes: Int64 = 0
    public fileprivate(set) var unindexedBytes: Int64 = 0
    public fileprivate(set) var totalBytes: Int64 = 0
    public fileprivate(set) var audioBytesByTrack: [UUID: Int64] = [:]
    public fileprivate(set) var unavailableEntries = 0

    fileprivate mutating func add(_ bytes: Int64, to field: WritableKeyPath<Self, Int64>) throws {
        let (total, overflow) = totalBytes.addingReportingOverflow(bytes)
        guard !overflow else { throw CocoaError(.fileReadUnknown) }
        self[keyPath: field] += bytes
        totalBytes = total
    }
}

extension LibraryStorage {
    /// Inspect only the app's direct library paths; no file contents, recursive traversal or cleanup.
    @concurrent
    public func usage(for tracks: [Track]) async throws -> LibraryStorageUsage {
        try Self.requireDirectory(root)
        try Task.checkCancellation()
        let audioIDs = Dictionary(
            tracks.lazy.filter(\.hasOwnedFileName).map { ($0.fileName, $0.id) }, uniquingKeysWith: { first, _ in first }
        )
        let artworkNames = Set(tracks.lazy.map { "\($0.id.uuidString).jpg" })
        let lyricsNames = Set(tracks.lazy.map { "\($0.id.uuidString).lrc" })
        // The separately imported lyrics sidecars are optional; inspecting older libraries must not create this directory.
        let lyrics = root.appendingPathComponent("Lyrics", isDirectory: true)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var result = LibraryStorageUsage()
        for directory in [music, artwork, lyrics] {
            try Task.checkCancellation()
            do { try Self.requireDirectory(directory) } catch let error where directory == lyrics && error.isMissingFile
            {
                continue
            }
            let audio = directory == music
            let cover = directory == artwork
            let files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys))
            for file in files {
                try Task.checkCancellation()
                let name = file.lastPathComponent
                let indexed = audio ? audioIDs[name] != nil : (cover ? artworkNames : lyricsNames).contains(name)
                guard indexed || Self.hasUUIDFileName(name, extension: audio ? nil : (cover ? "jpg" : "lrc")) else {
                    continue
                }
                guard let bytes = Self.regularSize(file, keys: keys) else {
                    result.unavailableEntries += 1
                    continue
                }
                if let id = audioIDs[name], audio {
                    result.audioBytesByTrack[id] = bytes
                    try result.add(bytes, to: \.audioBytes)
                } else if indexed {
                    try result.add(bytes, to: cover ? \.artworkBytes : \.lyricsBytes)
                } else {
                    try result.add(bytes, to: \.unindexedBytes)
                }
            }
        }
        for name in ["library.json", "playback.json", "playback-position.json"] {
            try Task.checkCancellation()
            let file = root.appendingPathComponent(name)
            do {
                let values = try file.resourceValues(forKeys: keys)
                if let bytes = Self.regularSize(values) {
                    try result.add(bytes, to: \.catalogBytes)
                } else {
                    result.unavailableEntries += 1
                }
            } catch let error where error.isMissingFile { continue }
        }
        return result
    }

    private static func hasUUIDFileName(_ name: String, extension ext: String?) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil else { return false }
        let suffix = parts[1]
        return ext.map { suffix == $0 } ?? (!suffix.isEmpty && suffix.utf8.isLowercaseAlphanumeric)
    }

    private static func regularSize(_ file: URL, keys: Set<URLResourceKey>) -> Int64? {
        guard let values = try? file.resourceValues(forKeys: keys) else { return nil }
        return regularSize(values)
    }

    private static func regularSize(_ values: URLResourceValues) -> Int64? {
        guard values.isRegularFile == true, values.isSymbolicLink == false,
            let bytes = values.fileSize, bytes >= 0
        else { return nil }
        return Int64(bytes)
    }
}
