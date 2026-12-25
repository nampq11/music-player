import Foundation
import Testing

@testable import PlayerCore

@Test func tracksRejectUnsafePathsAndRoundTrip() throws {
    let original = queueTrack("Test")
    #expect(original.hasSafeFileName)
    let invalid = Track(
        fileName: "../secret", title: "Unsafe", artist: "",
        album: "", duration: 1, format: "WAV", byteCount: 1)
    #expect(!invalid.hasSafeFileName)
    let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(original))
    #expect(restored == original)
}

@Test func searchMatchesTitleArtistOrAlbumIgnoringCase() {
    let song = Track(
        fileName: "\(UUID()).flac", title: "Night Drive", artist: "Artist", album: "Album",
        duration: 60, format: "FLAC", byteCount: 100)
    #expect(song.matches(" drive") && song.matches("ARTIST") && song.matches("alb"))
    #expect(!song.matches("morning") && !song.matches("  "))
}
