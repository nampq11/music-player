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
    public let sampleRate: Double?

    public init(
        id: UUID = UUID(),
        fileName: String,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        format: String,
        byteCount: Int64,
        sampleRate: Double? = nil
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
    }

    public var hasSafeFileName: Bool {
        !fileName.isEmpty && fileName != "." && fileName != ".."
            && !fileName.contains("/") && !fileName.contains("\\")
    }
}
