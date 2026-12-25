import Foundation
import Testing

@testable import PlayerCore

@Test func queueStartsAtSelectedTrackAndStopsAtBoundaries() {
    let first = queueTrack("First")
    let second = queueTrack("Second")
    let third = queueTrack("Third")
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

@Test func collectionPlaybackKeepsEveryOccurrenceAndRestoresDisplayedOrderAfterShuffle() throws {
    let first = queueTrack("First")
    let second = queueTrack("Second")
    let songs = [second, first, second]
    var queue = PlaybackQueue()
    queue.cycleRepeatMode()
    let started = queue.startCollection(songs, shuffled: true)
    let selected = try #require(started)
    let current = try #require(queue.currentEntryID)
    #expect(queue.isShuffled && queue.currentIndex == 0 && queue.current == selected)
    #expect(Set(queue.entries.map(\.id)).count == songs.count)
    #expect(queue.tracks.filter { $0.id == second.id }.count == 2)
    let shuffled = queue.entries
    let bytes = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 2))
    let restored = try JSONDecoder().decode(PlaybackBookmark.self, from: bytes).restore(using: [first, second])
    var reopened = restored.queue
    #expect(restored.position == 2 && reopened.isShuffled && reopened.currentEntryID == current)
    #expect(reopened.entries == shuffled && reopened.repeatMode == .all)
    reopened.toggleShuffle()
    #expect(reopened.tracks == songs && reopened.currentEntryID == current && reopened.current == selected)
    let original = reopened.entries
    queue.toggleShuffle()
    #expect(queue.entries == original)

    // Play All explicitly exits an existing shuffle and always starts at the first displayed occurrence.
    queue.toggleShuffle()
    #expect(queue.startCollection([first, second], shuffled: false) == first)
    #expect(
        queue.tracks == [first, second] && queue.currentIndex == 0 && !queue.isShuffled && queue.repeatMode == .all)
    #expect(Set(queue.entries.map(\.id)).isDisjoint(with: original.map(\.id)))
}

@Test func emptyCollectionActionsDoNotInterruptAndSingleTrackShuffleIsReversible() throws {
    let only = queueTrack("Only")
    var queue = PlaybackQueue()
    #expect(queue.startCollection([], shuffled: true) == nil && !queue.isShuffled)
    queue.cycleRepeatMode()
    queue.cycleRepeatMode()
    #expect(queue.startCollection([only], shuffled: true) == only)
    let occurrence = try #require(queue.currentEntryID)
    #expect(queue.isShuffled && queue.repeatMode == .one && queue.advanceAfterEnd() == only)
    #expect(queue.startCollection([], shuffled: false) == nil)
    #expect(queue.currentEntryID == occurrence && queue.isShuffled)
    queue.toggleShuffle()
    #expect(queue.entries.count == 1 && queue.currentEntryID == occurrence && !queue.isShuffled)
}

@Test func emptyAndMissingSelectionAreSafe() {
    var queue = PlaybackQueue()
    #expect(queue.current == nil)
    #expect(queue.next() == nil)
    #expect(queue.replace(with: [queueTrack("One")], startingAt: UUID()) == nil)
    #expect(!queue.hasNext)
    #expect(!queue.hasPrevious)
}

@Test func duplicateOccurrencesSurviveEditsWithoutChangingThePlayingSong() throws {
    let a = queueTrack("A")
    let b = queueTrack("B")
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

@Test(arguments: [QueuePlacement.next, .last])
func enqueueIntoAnEmptyQueueSelectsOnlyTheFirstOccurrence(_ placement: QueuePlacement) {
    let a = queueTrack("A")
    let b = queueTrack("B")
    var queue = PlaybackQueue()
    queue.enqueue([], at: placement)
    #expect(queue.currentEntryID == nil && queue.entries.isEmpty)
    queue.enqueue([b, a, b], at: placement)
    let entries = queue.entries
    #expect(queue.tracks == [b, a, b] && !queue.isShuffled)
    #expect(Set(entries.map(\.id)).count == 3 && queue.currentEntryID == entries[0].id)
    queue.enqueue([], at: placement)
    #expect(queue.entries == entries && queue.currentEntryID == entries[0].id)
}

@Test func nextAndLastKeepThePlayingOccurrenceAndCollectionOrder() {
    let a = queueTrack("A")
    let b = queueTrack("B")
    let c = queueTrack("C")
    var queue = PlaybackQueue()
    queue.enqueue([a, b, a, c], at: .last)
    let original = queue.entries
    queue.selectEntry(original[2].id)
    queue.cycleRepeatMode()
    queue.cycleRepeatMode()
    queue.enqueue([c, a], at: .next)
    queue.enqueue([b], at: .next)
    queue.enqueue([c, b], at: .last)
    #expect(queue.tracks == [a, b, a, b, c, a, c, c, b])
    #expect(Set(queue.entries.map(\.id)).count == queue.entries.count)
    #expect(queue.currentEntryID == original[2].id && queue.repeatMode == .one)
    #expect(queue.advanceAfterEnd() == a && queue.currentEntryID == original[2].id)
    #expect(queue.next() == b && queue.currentEntryID != original[1].id)
}

@Test func shuffledInsertionsRestoreBothOrdersAndTheCurrentPlayhead() throws {
    let a = queueTrack("A")
    let b = queueTrack("B")
    let c = queueTrack("C")
    var queue = PlaybackQueue()
    queue.enqueue([a, b, a, c], at: .last)
    let original = queue.entries
    queue.toggleShuffle()
    queue.selectEntry(original[2].id)
    queue.cycleRepeatMode()
    let before = queue.entries
    let insertion = try #require(queue.currentIndex) + 1
    queue.enqueue([b, a], at: .next)
    let added = Array(queue.entries[insertion..<(insertion + 2)])
    queue.enqueue([c], at: .last)
    let last = try #require(queue.entries.last)
    #expect(added.map(\.track) == [b, a] && last.track == c)
    #expect(queue.entries == Array(before.prefix(insertion)) + added + Array(before.dropFirst(insertion)) + [last])
    #expect(queue.currentEntryID == original[2].id && queue.isShuffled)

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    _ = try store.saveQueue(queue, position: 17.25)
    let restored = try #require(try store.restore(using: [a, b, c]))
    var resumed = restored.queue
    #expect(resumed.entries == queue.entries && resumed.currentEntryID == original[2].id)
    #expect(resumed.isShuffled && resumed.repeatMode == .all && restored.position == 17.25)
    resumed.toggleShuffle()
    #expect(resumed.entries == Array(original.prefix(3)) + added + [original[3], last])
    #expect(resumed.currentEntryID == original[2].id)
    queue.move(fromOffsets: IndexSet(integer: queue.entries.count - 1), toOffset: 0)
    #expect(!queue.isShuffled && queue.entries.first == last && queue.currentEntryID == original[2].id)
}

@Test func aMoveOutsideTheQueueChangesNothing() {
    let songs = (1...3).map { queueTrack("Track \($0)") }
    var queue = PlaybackQueue()
    queue.replace(with: songs, startingAt: songs[0].id)
    queue.toggleShuffle()
    let visible = queue.entries
    queue.move(fromOffsets: IndexSet([0]), toOffset: 4)
    queue.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
    queue.move(fromOffsets: IndexSet(), toOffset: 0)
    #expect(queue.entries == visible && queue.isShuffled)
}

@Test func shuffleIsReversibleAndManualReorderUsesTheVisibleSequence() throws {
    let songs = (1...6).map { queueTrack("Track \($0)") }
    var queue = PlaybackQueue()
    queue.replace(with: songs, startingAt: songs[1].id)
    let original = queue.entries.map(\.id)
    queue.toggleShuffle()
    #expect(queue.isShuffled)
    #expect(Array(queue.entries.prefix(2).map(\.id)) == Array(original.prefix(2)))
    #expect(Set(queue.entries.map(\.id)) == Set(original))
    let extra = queueTrack("Extra")
    queue.enqueue(extra)
    let extraID = try #require(queue.entries.last).id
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

@Test func anEmptyQueueIsNeverShuffled() throws {
    let songs = (1...3).map { queueTrack("Track \($0)") }
    func shuffledQueue() -> PlaybackQueue {
        var queue = PlaybackQueue()
        queue.replace(with: songs, startingAt: songs[0].id)
        queue.toggleShuffle()
        return queue
    }
    var empty = PlaybackQueue()
    empty.toggleShuffle()
    #expect(!empty.isShuffled)

    // Draining the queue ends shuffle, so songs queued afterwards play in the order shown.
    var queue = shuffledQueue()
    for entry in queue.entries { queue.removeEntry(entry.id) }
    #expect(queue.entries.isEmpty && !queue.isShuffled)
    for song in songs { queue.enqueue(song) }
    #expect(!queue.isShuffled && queue.tracks == songs)

    // So does reconciling away every track, or a replacement that finds none of them.
    queue = shuffledQueue()
    queue.reconcile(with: [])
    #expect(queue.entries.isEmpty && !queue.isShuffled)
    queue = shuffledQueue()
    #expect(queue.replace(with: songs, startingAt: UUID()) == nil && !queue.isShuffled)

    // A valid shuffled bookmark can also become empty when no track is still in the library.
    let expired = PlaybackBookmark(queue: shuffledQueue(), position: 12)
    let restored = try expired.restore(using: [])
    queue = restored.queue
    #expect(queue.entries.isEmpty && !queue.isShuffled && queue.currentEntryID == nil)
    #expect(restored.position == 0 && restored.requiresSnapshot)
    _ = try PlaybackBookmark(queue: queue, position: 0).restore(using: [])
    queue.enqueue(songs, at: .next)
    #expect(!queue.isShuffled && queue.tracks == songs && queue.current == songs[0])

    // A bookmark cannot claim shuffle without entries.
    let absent = try JSONEncoder().encode(PlaybackBookmark(queue: PlaybackQueue(), position: 0))
    let json = try #require(JSONSerialization.jsonObject(with: absent) as? [String: Any])
    let claimed = try JSONSerialization.data(withJSONObject: json.merging(["originalOrder": []]) { _, new in new })
    let bookmark = try JSONDecoder().decode(PlaybackBookmark.self, from: claimed)
    #expect(throws: CocoaError.self) { try bookmark.restore(using: songs) }
}

@Test func explicitSkippingAndAutomaticRepeatAreDistinct() {
    let a = queueTrack("A")
    let b = queueTrack("B")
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

@Test func clearQueueKeepsTheExactCurrentOccurrencePositionAndRepeatSetting() throws {
    let first = queueTrack("First")
    let second = queueTrack("Second")
    var queue = PlaybackQueue()
    queue.startCollection([first, second, first, second], shuffled: false)
    let current = queue.entries[2]
    queue.selectEntry(current.id)
    queue.toggleShuffle()
    queue.cycleRepeatMode()
    #expect(queue.upcomingDuration == second.duration)
    let confirmed = queue
    let cleared = queue.clearKeepingCurrent(ifMatching: confirmed)
    #expect(cleared)
    #expect(queue.entries == [current] && queue.currentIndex == 0 && queue.repeatMode == .all)
    #expect(queue.upcomingDuration == 0 && !queue.isShuffled)
    let bookmark = PlaybackBookmark(queue: queue, position: 31)
    let restored = try bookmark.restore(using: [first, second])
    #expect(restored.position == 31 && restored.queue.entries == [current])
    let single = queue.clearKeepingCurrent(ifMatching: restored.queue)
    #expect(single)
}

@Test func queueDurationsCountOccurrencesAndClearRejectsAnInterveningSelectionOrEdit() {
    let a = queueTrack("A")
    let b = queueTrack("B")
    var queue = PlaybackQueue()
    #expect(queue.upcomingDuration == 0)
    queue.startCollection([a, b, b], shuffled: false)
    #expect(queue.upcomingDuration == b.duration * 2)
    let confirmed = queue
    queue.next()
    let afterNext = queue.clearKeepingCurrent(ifMatching: confirmed)
    #expect(!afterNext && queue.entries == confirmed.entries)
    queue.previous()
    queue.enqueue(a)
    let afterAppend = queue.clearKeepingCurrent(ifMatching: confirmed)
    #expect(!afterAppend && queue.entries.count == 4)
    queue.removeEntry(queue.entries[3].id)
    queue.move(fromOffsets: IndexSet(integer: 1), toOffset: 3)
    // Even a reorder of identical track IDs changes the occurrences the user reviewed.
    let afterReorder = queue.clearKeepingCurrent(ifMatching: confirmed)
    #expect(!afterReorder && queue.entries.count == 3)
}
