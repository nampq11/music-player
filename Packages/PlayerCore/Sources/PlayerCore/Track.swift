import Foundation

public struct Track: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileName: String
    public let title: String
    public let artist: String
    public let album: String
    public let duration: Double
    public let format: String
    public let byteCount: Int64
    public private(set) var sampleRate: Double?
    // Optional additions keep the original, unversioned library readable.
    public let codec: String?
    public let channels: Int?
    public let bitDepth: Int?
    public let estimatedBitrate: Double?
    public let contentHash: String?
    public let artworkAvailable: Bool?
    public internal(set) var albumTags: AlbumTags?
    public internal(set) var replayGain: ReplayGainTags?
    public internal(set) var descriptiveTags: DescriptiveTags?
    public let addedAt: Date?
    public var genre: String? { descriptiveTags?.genre }
    public var releaseYear: Int? { descriptiveTags?.releaseYear }

    public init(
        id: UUID = UUID(),
        fileName: String,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        format: String,
        byteCount: Int64,
        sampleRate: Double? = nil,
        codec: String? = nil,
        channels: Int? = nil,
        bitDepth: Int? = nil,
        estimatedBitrate: Double? = nil,
        contentHash: String? = nil,
        artworkAvailable: Bool? = nil,
        albumTags: AlbumTags? = nil,
        replayGain: ReplayGainTags? = nil,
        descriptiveTags: DescriptiveTags? = nil, addedAt: Date? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.format = format
        self.byteCount = byteCount
        self.sampleRate = sampleRate
        self.codec = codec
        self.channels = channels
        self.bitDepth = bitDepth
        self.estimatedBitrate = estimatedBitrate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.contentHash = contentHash
        self.artworkAvailable = artworkAvailable
        self.albumTags = albumTags
        self.replayGain = replayGain
        self.descriptiveTags = descriptiveTags
        self.addedAt = addedAt
    }

    // The first importer stored the raw Core Audio sample rate, including its zero/unknown sentinel.
    var migratedFromLegacyArray: Track {
        var track = self
        if track.sampleRate == 0 { track.sampleRate = nil }
        return track
    }

    public var hasSafeFileName: Bool {
        !fileName.isEmpty && fileName != "." && fileName != ".."
            && !fileName.contains("/") && !fileName.contains("\\")
            && fileName.rangeOfCharacter(from: .controlCharacters) == nil
    }

    /// Both the legacy importer and current importer allocate filenames from the track ID.
    public var hasOwnedFileName: Bool {
        guard hasSafeFileName, let dot = fileName.lastIndex(of: ".") else { return false }
        let suffix = fileName[fileName.index(after: dot)...]
        return UUID(uuidString: String(fileName[..<dot])) == id && !suffix.isEmpty
            && suffix.utf8.isLowercaseAlphanumeric
    }

    /// Include both performing and album artists when searching a compilation.
    public func matches(_ term: String) -> Bool {
        let text = SearchText(term)
        return !text.isEmpty
            && ([title, artist, album].contains { text.rank($0) != .max }
                || albumTags?.artist.map { text.rank($0) != .max } == true)
    }
}

extension Sequence where Element == UInt8 {
    /// Lowercase ASCII letters and digits are the only characters allowed in an owned file extension.
    var isLowercaseAlphanumeric: Bool {
        allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
    }
}
