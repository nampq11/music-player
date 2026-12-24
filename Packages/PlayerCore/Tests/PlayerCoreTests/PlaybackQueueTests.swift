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

@Test func duplicateOccurrencesSurviveEditsWithoutChangingThePlayingSong() throws {
    let a = track("A"), b = track("B")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    queue.enqueue(b)
    queue.enqueue(a)
    let original = queue.entries.map(\.id)
    #expect(Set(original).count == 3)
    #expect(queue.selectEntry(original[2]) == a)
    queue.move(fromOffsets: IndexSet([0, 2]), toOffset: 3)
    #expect(queue.entries.map(\.id) == [original[1], original[0], original[2]])
    #expect(queue.currentEntryID == original[2])
    queue.removeEntry(original[0])
    #expect(queue.tracks == [b, a])
    #expect(queue.currentEntryID == original[2])
    queue.removeEntry(original[2])
    #expect(queue.current == b)
    queue.removeEntry(original[1])
    #expect(queue.entries.isEmpty && queue.current == nil)
}

@Test func shuffleIsReversibleAndManualReorderUsesTheVisibleSequence() {
    let songs = (1...6).map { track("Track \($0)") }
    var queue = PlaybackQueue()
    queue.replace(with: songs, startingAt: songs[1].id)
    let original = queue.entries.map(\.id)
    queue.toggleShuffle()
    #expect(queue.isShuffled)
    #expect(Array(queue.entries.prefix(2).map(\.id)) == Array(original.prefix(2)))
    #expect(Set(queue.entries.map(\.id)) == Set(original))
    let extra = track("Extra")
    queue.enqueue(extra)
    let extraID = queue.entries.last!.id
    queue.removeEntry(original[3])
    queue.toggleShuffle()
    #expect(queue.entries.map(\.id) == original.filter { $0 != original[3] } + [extraID])
    #expect(queue.currentEntryID == original[1])
    queue.toggleShuffle()
    let visible = queue.entries
    queue.move(fromOffsets: IndexSet(integer: 0), toOffset: queue.entries.count)
    #expect(!queue.isShuffled)
    #expect(queue.entries == Array(visible.dropFirst()) + [visible[0]])
    #expect(queue.currentEntryID == original[1])
}

@Test func explicitSkippingAndAutomaticRepeatAreDistinct() {
    let a = track("A"), b = track("B")
    var queue = PlaybackQueue()
    queue.replace(with: [a, b], startingAt: b.id)
    #expect(queue.advanceAfterEnd() == nil)
    queue.cycleRepeatMode()
    #expect(queue.repeatMode == .all)
    #expect(queue.advanceAfterEnd() == a)
    #expect(queue.previous() == b)
    queue.cycleRepeatMode()
    #expect(queue.repeatMode == .one)
    #expect(queue.advanceAfterEnd() == b)
    #expect(queue.next() == nil)
    #expect(queue.previous() == a)
    #expect(queue.next() == b)
    queue.cycleRepeatMode()
    #expect(queue.repeatMode == .off)
}

@Test func bookmarkRestoresOccurrencesModesAndPositionAgainstTheCurrentLibrary() throws {
    let a = track("A"), b = track("B"), c = track("C")
    var original = PlaybackQueue()
    original.replace(with: [a, b, c, b], startingAt: b.id)
    original.toggleShuffle()
    original.cycleRepeatMode()
    let bookmark = PlaybackBookmark(queue: original, position: 17.25)
    let data = try JSONEncoder().encode(bookmark)
    let decoded = try JSONDecoder().decode(PlaybackBookmark.self, from: data)
    let restored = try decoded.restore(using: [c, a, b])
    var queue = restored.queue
    let time = restored.position
    #expect(time == 17.25)
    #expect(queue.entries == original.entries && queue.currentEntryID == original.currentEntryID)
    #expect(queue.isShuffled && queue.repeatMode == .all)
    queue.toggleShuffle()
    #expect(queue.tracks == [a, b, c, b])
    let reduced = try decoded.restore(using: [a, c])
    original.reconcile(with: [a, c])
    #expect(reduced.queue.entries == original.entries && reduced.queue.currentEntryID == original.currentEntryID)
    #expect(reduced.position == 0)
    let oversized = PlaybackBookmark(queue: queue, position: 1_000)
    #expect(try oversized.restore(using: [a, b, c]).position == b.duration)
}

@Test func malformedPlaybackCheckpointsAreRejectedInsteadOfStartingUnexpectedAudio() throws {
    let a = track("A")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let data = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 0))
    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let entries = try #require(json["entries"] as? [[String: Any]])
    for field in [["version": 9], ["selected": UUID().uuidString],
                  ["entries": entries + entries], ["originalOrder": []], ["seconds": -1]] as [[String: Any]] {
        let altered = try JSONSerialization.data(withJSONObject: json.merging(field) { _, new in new })
        let invalid = try JSONDecoder().decode(PlaybackBookmark.self, from: altered)
        #expect(throws: (any Error).self) { try invalid.restore(using: [a]) }
    }
}
