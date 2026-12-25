import Foundation
import Testing

@testable import PlayerCore

func catalogTrack(_ title: String = "Song", hash: String? = nil, artist: String = "Artist", album: String = "Album")
    -> Track
{
    let id = UUID()
    return Track(
        id: id, fileName: "\(id).wav", title: title, artist: artist, album: album,
        duration: 5, format: "WAV", byteCount: 4, contentHash: hash)
}

func queueTrack(_ title: String) -> Track {
    Track(
        fileName: "\(UUID()).flac", title: title, artist: "Test",
        album: "Test", duration: 60, format: "FLAC", byteCount: 100)
}

func collectionTrack(
    _ id: Int, _ title: String, artist: String = "Unknown artist", genre: String? = nil, year: Int? = nil,
    codec: String? = nil, imported: Date? = nil
) throws -> Track {
    let uuid = try #require(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", id)))
    return Track(
        id: uuid, fileName: "\(uuid).m4a", title: title, artist: artist, album: "Album", duration: 12,
        format: "M4A", byteCount: 300, codec: codec, descriptiveTags: DescriptiveTags(genre: genre, releaseYear: year),
        addedAt: imported)
}
