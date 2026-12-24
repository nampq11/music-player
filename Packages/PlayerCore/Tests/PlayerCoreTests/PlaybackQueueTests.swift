import Foundation
import Testing
@testable import PlayerCore

private func track(_ title: String) -> Track {
    Track(fileName: "\(UUID()).flac", title: title, artist: "Test",
          album: "Test", duration: 60, format: "FLAC", byteCount: 100)
}

@Test func queueStartsAtSelectedTrackAndStopsAtBoundaries() {
    let first = track("First")
    let second = track("Second")
    let third = track("Third")
    var queue = PlaybackQueue()
    #expect(queue.replace(with: [first, second, third], startingAt: second.id) == second)
    #expect(queue.hasNext)
    #expect(queue.hasPrevious)
    #expect(queue.next() == third)
    #expect(queue.next() == nil)
    #expect(queue.current == third)
    #expect(queue.previous() == second)
    #expect(queue.previous() == first)
    #expect(queue.previous() == nil)
    #expect(queue.current == first)
}

@Test func emptyAndMissingSelectionAreSafe() {
    var queue = PlaybackQueue()
    #expect(queue.current == nil)
    #expect(queue.next() == nil)
    #expect(queue.replace(with: [track("One")], startingAt: UUID()) == nil)
    #expect(!queue.hasNext)
    #expect(!queue.hasPrevious)
}

@Test func tracksRejectUnsafePathsAndRoundTrip() throws {
    let original = track("Test")
    #expect(original.hasSafeFileName)
    let invalid = Track(fileName: "../secret", title: "Unsafe", artist: "",
                        album: "", duration: 1, format: "WAV", byteCount: 1)
    #expect(!invalid.hasSafeFileName)
    let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(original))
    #expect(restored == original)
}
