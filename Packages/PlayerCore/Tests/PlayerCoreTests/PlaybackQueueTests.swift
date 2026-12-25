import Foundation
import Testing

@testable import PlayerCore

private func track(_ title: String) -> Track {
    Track(
        fileName: "\(UUID()).flac", title: title, artist: "Test",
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

@Test func collectionPlaybackKeepsEveryOccurrenceAndRestoresDisplayedOrderAfterShuffle() throws {
    let first = track("First")
    let second = track("Second")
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
    let only = track("Only")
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

private struct ShuffleTestRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

@Test func freshShuffleReducesRecentStartsAcrossSeededCycles() {
    let songs = (0..<100).map { track("Song \($0)") }
    let source = songs.map { QueueEntry($0) }
    let recent = songs.prefix(20).map(\.id)
    let recentSet = Set(recent)
    func recentStarts(_ mode: ShuffleMode) -> Int {
        let policy = ShufflePolicy(mode: mode, recentTrackIDs: recent)
        var random = ShuffleTestRandom(state: 2026)
        var count = 0
        for _ in 0..<512 {
            var arranged = source[...]
            policy.shuffle(&arranged, using: &random)
            count += arranged.prefix(5).filter { recentSet.contains($0.track.id) }.count
        }
        return count
    }
    let standard = recentStarts(.standard)
    let fresh = recentStarts(.fresh)
    print("Recent occurrences in the first five (512 cycles): Standard \(standard)/2560; Fresh \(fresh)/2560.")
    #expect(fresh > 0 && fresh * 2 < standard)
}

@Test func shuffleUsesOnlyBoundedRecentStartsAndPreservesLargeDuplicateCollections() {
    let songs = (0..<40).map { track("Song \($0)") }
    let source = (0..<10_000).map { QueueEntry(songs[$0 % songs.count]) }
    func arranged(_ policy: ShufflePolicy) -> [UUID] {
        var random = ShuffleTestRandom(state: 11)
        var entries = source[...]
        policy.shuffle(&entries, using: &random)
        return entries.map(\.id)
    }
    let standard = arranged(.standard)
    let expired = Array(repeating: UUID(), count: ShufflePolicy.historyWindow) + songs.map(\.id)
    #expect(arranged(ShufflePolicy(mode: .fresh, recentTrackIDs: expired)) == standard)
    #expect(arranged(ShufflePolicy(mode: .fresh)) == standard)
    let policy = ShufflePolicy(mode: .fresh, recentTrackIDs: [songs[0].id, songs[1].id])
    let fresh = arranged(policy)
    #expect(fresh == arranged(policy))
    #expect(fresh.count == source.count && Set(fresh) == Set(source.map(\.id)))
}

@Test func freshCycleContinuesFromSavedOccurrenceThroughEditsAndRepeat() throws {
    let a = track("A")
    let b = track("B")
    let c = track("C")
    let d = track("D")
    let policy = ShufflePolicy(mode: .fresh, recentTrackIDs: [b.id])
    var queue = PlaybackQueue()
    queue.cycleRepeatMode()
    queue.startCollection([a, b, a, c], shuffled: true, policy: policy)
    queue.enqueue([d, a], at: .next)
    queue.enqueue([b], at: .last)
    // Removing an occurrence does not drop other copies of that song or change the relative order.
    let removed = try #require(queue.entries.last).id
    queue.removeEntry(removed)
    let cycle = queue.entries.map(\.id)
    #expect(Set(cycle).count == 6 && queue.tracks.filter { $0.id == a.id }.count == 3)
    #expect(queue.currentEntryID == cycle[0])
    _ = queue.advanceAfterEnd()
    #expect(queue.currentEntryID == cycle[1])

    // A paused app reloads the saved cursor/order, not a new shuffle based on today's history.
    let encoded = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 13))
    let restored = try JSONDecoder().decode(PlaybackBookmark.self, from: encoded).restore(using: [a, b, c, d])
    var resumed = restored.queue
    #expect(restored.position == 13 && resumed.currentEntryID == cycle[1] && resumed.entries == queue.entries)
    for id in cycle.dropFirst(2) {
        _ = resumed.advanceAfterEnd()
        #expect(resumed.currentEntryID == id)
    }
    _ = resumed.advanceAfterEnd()
    #expect(resumed.currentEntryID == cycle[0] && resumed.entries == queue.entries)
    resumed.cycleRepeatMode()
    _ = resumed.advanceAfterEnd()
    #expect(resumed.currentEntryID == cycle[0])  // Repeat One replays the occurrence intentionally.
    _ = resumed.next()
    #expect(resumed.currentEntryID == cycle[1])  // Explicit Next ignores Repeat One.
    _ = resumed.selectEntry(cycle[4])
    resumed.cycleRepeatMode()  // Off
    _ = resumed.advanceAfterEnd()
    #expect(resumed.currentEntryID == cycle[5] && resumed.advanceAfterEnd() == nil)

    let beforeRemoval = resumed.entries
    resumed.reconcile(with: [a, c, d])
    #expect(resumed.entries == beforeRemoval.filter { $0.track.id != b.id })
    let afterRemoval = resumed.entries
    resumed.move(fromOffsets: IndexSet(integer: 0), toOffset: afterRemoval.count)
    #expect(!resumed.isShuffled && resumed.entries == Array(afterRemoval.dropFirst()) + [afterRemoval[0]])
}

@Test func shuffleExclusionsDoNotRewriteExplicitQueuesOrStartAnEmptySelection() {
    let a = track("A")
    let b = track("B")
    let hidden = track("Hidden")
    let policy = ShufflePolicy(mode: .fresh, recentTrackIDs: [b.id], hiddenTrackIDs: [hidden.id])
    var queue = PlaybackQueue()
    queue.startCollection([a, hidden, b], shuffled: true, policy: policy)
    #expect(Set(queue.tracks.map(\.id)) == [a.id, b.id])
    let current = queue.currentEntryID
    let prior = queue.entries
    #expect(queue.startCollection([hidden, hidden], shuffled: true, policy: policy) == nil)
    #expect(queue.currentEntryID == current && queue.entries == prior)
    #expect(queue.replace(with: [hidden, a, hidden, b], startingAt: hidden.id, policy: policy) == hidden)
    queue.toggleShuffle(policy: policy)
    #expect(queue.tracks == [hidden, a, b])
    #expect(queue.startCollection([hidden, hidden], shuffled: false, policy: policy) == hidden)
    queue.enqueue([b], at: .last)
    let explicit = queue.entries
    queue.toggleShuffle(policy: policy)
    #expect(queue.currentEntryID == explicit[0].id && Set(queue.entries.map(\.id)) == Set(explicit.map(\.id)))
    queue.toggleShuffle()
    #expect(queue.entries == explicit)
}

@Test func shuffleStyleDefaultsToStandardAndPersists() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(ShuffleMode.load(from: defaults) == .standard)
    ShuffleMode.fresh.save(to: defaults)
    #expect(ShuffleMode.load(from: defaults) == .fresh)
    defaults.set("unknown", forKey: "shuffleMode")
    #expect(ShuffleMode.load(from: defaults) == .standard)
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

@Test func duplicateOccurrencesSurviveEditsWithoutChangingThePlayingSong() throws {
    let a = track("A")
    let b = track("B")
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
    let a = track("A")
    let b = track("B")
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
    let a = track("A")
    let b = track("B")
    let c = track("C")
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
    let a = track("A")
    let b = track("B")
    let c = track("C")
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
    let songs = (1...3).map { track("Track \($0)") }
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
    let songs = (1...3).map { track("Track \($0)") }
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
    let a = track("A")
    let b = track("B")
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
    let a = track("A")
    let b = track("B")
    let c = track("C")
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
    for field in [
        ["version": 9], ["selected": UUID().uuidString],
        ["entries": entries + entries], ["originalOrder": []], ["seconds": -1],
    ] as [[String: Any]] {
        let altered = try JSONSerialization.data(withJSONObject: json.merging(field) { _, new in new })
        let invalid = try JSONDecoder().decode(PlaybackBookmark.self, from: altered)
        #expect(throws: (any Error).self) { try invalid.restore(using: [a]) }
    }
}

@Test func interruptedPlaybackCanBeExplicitlyRequestedWithoutAnEndNotification() {
    var intent = PlaybackIntent.paused
    intent.requestPlay()
    intent.interruptionBegan()
    #expect(!intent.isRequested)
    #expect(intent == .interrupted)

    // A call can suspend the app without a matching "ended" event.
    intent.requestPlay()
    #expect(intent.isRequested)
    // A late recommendation must not cancel or restart a newer explicit request.
    let lateResume = intent.interruptionEnded(shouldResume: false)
    #expect(!lateResume)
    #expect(intent.isRequested)

    // A denied audio-session activation is handled as a pause in the service.
    intent.pause()
    #expect(!intent.isRequested)
    intent.requestPlay()
    #expect(intent.isRequested)
}

@Test func userPauseOrSleepTimerSupersedesPendingAutomaticResume() {
    var intent = PlaybackIntent.requested
    intent.interruptionBegan()
    intent.pause()
    let resumeAfterPause = intent.interruptionEnded(shouldResume: true)
    #expect(!resumeAfterPause)
    #expect(intent == .paused)
}

@Test func countdownUsesElapsedTimeAcrossTracksPausesAndInterruptions() throws {
    let start = ContinuousClock.now
    let first = UUID()
    let second = UUID()
    for minutes in [1, 5, 15, 30, 45, 60, 1440] {
        let timer = try #require(SleepTimer(minutes: minutes, now: start))
        let deadline = start.advanced(by: .seconds(minutes * 60))
        #expect(!timer.shouldPause(at: deadline.advanced(by: .milliseconds(-1)), ending: first))
        #expect(timer.keepingPlayableEntry(second) == timer && timer.keepingPlayableEntry(nil) == timer)
        #expect(timer.shouldPause(at: deadline))
        #expect(timer.shouldPause(at: deadline.advanced(by: .seconds(10)), ending: second))
    }
    for invalid in [Int.min, -1, 0, 1441, Int.max] {
        #expect(SleepTimer(minutes: invalid, now: start) == nil)
    }

    let timer = try #require(SleepTimer(minutes: 1, now: start))
    var intent = PlaybackIntent.requested
    intent.interruptionBegan()
    // Re-entering after suspension checks the same continuous deadline before honoring a resume recommendation.
    if timer.shouldPause(at: start.advanced(by: .seconds(90))) { intent.pause() }
    #expect(!intent.interruptionEnded(shouldResume: true) && intent == .paused)
}

@Test func endTimerFollowsOneOccurrenceNotTheSongOrItsPlaybackPosition() throws {
    let song = track("Repeated")
    var queue = PlaybackQueue()
    queue.enqueue([song, song], at: .last)
    let first = try #require(queue.currentEntryID)
    let timer = SleepTimer.endOfTrack(entryID: first)
    let later = ContinuousClock.now.advanced(by: .seconds(86_400))
    // Pausing, disconnecting an output, interrupting or seeking within the song does not end the occurrence.
    #expect(timer.keepingPlayableEntry(first) == timer && !timer.shouldPause(at: later))
    #expect(timer.shouldPause(ending: first))
    queue.cycleRepeatMode()
    queue.cycleRepeatMode()
    #expect(queue.repeatMode == .one && timer.shouldPause(ending: queue.currentEntryID))

    _ = queue.next()
    let second = try #require(queue.currentEntryID)
    #expect(queue.current == song && second != first)
    #expect(!timer.shouldPause(ending: second))
    #expect(timer.keepingPlayableEntry(second) == .off)
    #expect(timer.keepingPlayableEntry(nil) == .off)  // Failure or removal.
}

@Test func canceledAndReplacedTimersIgnoreTheEarlierDeadline() throws {
    let start = ContinuousClock.now
    let oldEnd = start.advanced(by: .seconds(60))
    let entry = UUID()
    let longer = try #require(SleepTimer(minutes: 15, now: start))
    #expect(!longer.shouldPause(at: oldEnd, ending: entry))
    #expect(!SleepTimer.endOfTrack(entryID: entry).shouldPause(at: oldEnd))
    #expect(!SleepTimer.off.shouldPause(at: oldEnd, ending: entry))
}

@Test func interruptionEndRespectsPriorIntentAndSystemRecommendation() {
    var intent = PlaybackIntent.requested
    intent.interruptionBegan()
    intent.interruptionBegan()
    let recommendedResume = intent.interruptionEnded(shouldResume: true)
    #expect(recommendedResume)
    #expect(intent.isRequested)
    intent.interruptionBegan()
    let deniedResume = intent.interruptionEnded(shouldResume: false)
    #expect(!deniedResume)
    #expect(intent == .paused)
    intent.interruptionBegan()
    let initiallyPausedResume = intent.interruptionEnded(shouldResume: true)
    #expect(!initiallyPausedResume)
    #expect(intent == .paused)
}

@Test func repeatedPositionWritesOnlyTouchTheSmallCheckpoint() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let a = track("A")
    var queue = PlaybackQueue()
    for _ in 0..<10_000 { queue.enqueue(a) }
    let generation = try store.saveQueue(queue, position: 3)
    let entryID = try #require(queue.currentEntryID)
    let snapshotBytes = try Data(contentsOf: snapshot)
    // A sentinel modification time detects any accidental rewrite even with identical bytes.
    let sentinel = Date(timeIntervalSince1970: 1_000_000)
    try FileManager.default.setAttributes([.modificationDate: sentinel], ofItemAtPath: snapshot.path)
    for position in [10.0, 20, 30] {
        try store.savePosition(generation: generation, entryID: entryID, position: position)
    }
    let after = try FileManager.default.attributesOfItem(atPath: snapshot.path)[.modificationDate] as? Date
    #expect(after == sentinel)
    #expect(try Data(contentsOf: snapshot) == snapshotBytes)
    #expect(try Data(contentsOf: progress).count < 200)
    let restored = try #require(try store.restore(using: [a]))
    #expect(restored.position == 30)
    #expect(restored.queue.entries == queue.entries)
    #expect(restored.generation == generation)
    #expect(!restored.requiresSnapshot)
}

@Test func stalePositionCannotOverrideANewSelectionQueueOrRepeatIteration() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let a = track("A")
    let b = track("B")
    var queue = PlaybackQueue()
    queue.replace(with: [a, b], startingAt: a.id)
    queue.cycleRepeatMode()
    queue.cycleRepeatMode()
    let oldGeneration = try store.saveQueue(queue, position: 4)
    let current = try #require(queue.currentEntryID)
    try store.savePosition(generation: oldGeneration, entryID: current, position: 42)
    #expect(try store.restore(using: [a, b])?.position == 42)

    // Repeat One reloads the same occurrence, yet must not restore old progress.
    _ = queue.advanceAfterEnd()
    #expect(queue.currentEntryID == current)
    let repeatGeneration = try store.saveQueue(queue, position: 0)
    #expect(repeatGeneration != oldGeneration)
    #expect(try store.restore(using: [a, b])?.position == 0)
    try store.savePosition(generation: repeatGeneration, entryID: current, position: 9)
    queue.enqueue(a)
    let changedGeneration = try store.saveQueue(queue, position: 11)
    #expect(try store.restore(using: [a, b])?.position == 11)
    try store.savePosition(generation: changedGeneration, entryID: current, position: 20)
    queue.next()
    let selectedGeneration = try store.saveQueue(queue, position: 1)
    #expect(try store.restore(using: [a, b])?.position == 1)
    // Even a matched generation cannot apply another occurrence's position.
    try store.savePosition(generation: selectedGeneration, entryID: current, position: 20)
    #expect(try store.restore(using: [a, b])?.position == 1)
    let selectedID = try #require(queue.currentEntryID)
    try store.savePosition(generation: selectedGeneration, entryID: selectedID, position: 35)
    let reduced = try #require(try store.restore(using: [a]))
    #expect(reduced.position == 0)
    #expect(reduced.requiresSnapshot)
    #expect(reduced.queue.current?.id == a.id)
}

@Test func legacySnapshotsAndInvalidProgressFallBackWithoutDamagingTheQueue() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let a = track("A")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let current = try #require(queue.currentEntryID)
    let generation = try store.saveQueue(queue, position: 5)
    for position in [-1.0, 61] {
        try store.savePosition(generation: generation, entryID: current, position: position)
        #expect(try store.restore(using: [a])?.position == 5)
    }
    try Data("broken".utf8).write(to: progress)
    #expect(try store.restore(using: [a])?.position == 5)
    // A prior v1 bookmark without a generation remains readable.
    var old = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: snapshot)) as? [String: Any])
    old.removeValue(forKey: "generation")
    try JSONSerialization.data(withJSONObject: old).write(to: snapshot)
    try store.savePosition(generation: generation, entryID: current, position: 42)
    let restored = try #require(try store.restore(using: [a]))
    #expect(restored.position == 5 && restored.generation == nil && restored.requiresSnapshot)
    #expect(restored.queue.entries == queue.entries)
}

@Test func damagedSnapshotsStartEmptyAndAreReplacedWhileUnknownVersionsAreRefused() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let a = track("A")
    let b = track("B")
    var queue = PlaybackQueue()
    queue.enqueue(a)
    _ = try store.saveQueue(queue, position: 5)
    let saved = try Data(contentsOf: snapshot)
    let json = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
    func altered(_ field: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: json.merging(field) { _, new in new })
    }
    // Damaged bytes of this version carry nothing to protect: one bad byte must not disable
    // checkpointing on this or any later launch.
    let dangling = try altered(["selected": UUID().uuidString])
    for damaged in [Data(saved.prefix(12)), Data("broken".utf8), dangling] {
        try damaged.write(to: snapshot)
        #expect(try store.restore(using: [a]) == nil)
        var replacement = PlaybackQueue()
        replacement.enqueue(b)
        let generation = try store.saveQueue(replacement, position: 0)
        let restored = try #require(try store.restore(using: [a, b]))
        #expect(restored.queue.entries == replacement.entries && restored.generation == generation)
    }

    // A snapshot written by another version is refused and left for that version,
    // including a body this version cannot decode.
    let unfamiliar = try altered(["version": 9, "seconds": "later"])
    for other in [try altered(["version": 9]), unfamiliar] {
        try other.write(to: snapshot)
        #expect(throws: CatalogError.unknownVersion) { try store.restore(using: [a]) }
        #expect(try Data(contentsOf: snapshot) == other)
    }
}

@Test func checkpointsRequireRegularFilesAndBoundOptionalProgress() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let store = PlaybackCheckpointStore(directory: directory)
    let snapshot = directory.appendingPathComponent("playback.json")
    let progress = directory.appendingPathComponent("playback-position.json")
    let external = directory.appendingPathComponent("external.json")
    let a = track("A")
    #expect(try store.restore(using: [a]) == nil)
    var queue = PlaybackQueue()
    queue.enqueue(a)
    let generation = try store.saveQueue(queue, position: 5)
    let current = try #require(queue.currentEntryID)
    try store.savePosition(generation: generation, entryID: current, position: 42)
    let valid = try Data(contentsOf: progress)
    try (valid + Data(repeating: 32, count: 1024)).write(to: progress)
    #expect(try store.restore(using: [a])?.position == 5)

    try valid.write(to: external)
    try files.removeItem(at: progress)
    try files.createSymbolicLink(at: progress, withDestinationURL: external)
    #expect(try store.restore(using: [a])?.position == 5)
    #expect(try Data(contentsOf: external) == valid)
    try files.removeItem(at: progress)
    try files.createDirectory(at: progress, withIntermediateDirectories: false)
    #expect(try store.restore(using: [a])?.position == 5)

    // A failed or unsafe structural checkpoint cannot be treated as an empty library.
    try files.removeItem(at: progress)
    try files.moveItem(at: snapshot, to: directory.appendingPathComponent("backup.json"))
    try files.createSymbolicLink(at: snapshot, withDestinationURL: directory.appendingPathComponent("backup.json"))
    #expect(throws: (any Error).self) { try store.restore(using: [a]) }
    try files.removeItem(at: snapshot)
    try files.createDirectory(at: snapshot, withIntermediateDirectories: false)
    try valid.write(to: progress)
    #expect(throws: (any Error).self) { try store.saveQueue(queue, position: 0) }
    #expect(try Data(contentsOf: progress) == valid)
}

@Test func clearQueueKeepsTheExactCurrentOccurrencePositionAndRepeatSetting() throws {
    let first = track("First")
    let second = track("Second")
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
    let a = track("A")
    let b = track("B")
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

@Test func naturalAutoplayNeverGrowsTheQueueOrOverridesManualOccurrencesOrRepeat() throws {
    let manual = [track("A"), track("B"), track("C")]
    let suggestions = [track("First suggestion"), track("Second suggestion")]
    var queue = PlaybackQueue()
    queue.startCollection(manual, shuffled: false)
    let manualIDs = queue.entries.map(\.id)
    #expect(queue.continueWithAutoplay(suggestions[0]) == false)
    _ = queue.selectEntry(manualIDs[2])
    queue.cycleRepeatMode()
    #expect(queue.continueWithAutoplay(suggestions[0]) == false)
    queue.cycleRepeatMode()
    #expect(queue.continueWithAutoplay(suggestions[0]) == false)
    queue.cycleRepeatMode()
    #expect(queue.continueWithAutoplay(suggestions[0]) == true)
    #expect(queue.entries.last?.isAutoplay == true)
    #expect(queue.current == suggestions[0])
    #expect(queue.continueWithAutoplay(suggestions[0]) == false)
    for i in 0..<120 {
        #expect(queue.continueWithAutoplay(suggestions[(i + 1) % 2]) == true)
        #expect(queue.entries.count == manual.count + 1)
    }
    let deliberate = track("Queued manually")
    queue.enqueue([deliberate], at: .next)
    #expect(queue.continueWithAutoplay(suggestions[1]) == false)
    #expect(queue.advanceAfterEnd() == deliberate)
    #expect(queue.continueWithAutoplay(suggestions[1]) == true)
    #expect(Array(queue.entries.prefix(3).map(\.id)) == manualIDs)
    #expect(queue.entries[3].track == deliberate && !queue.entries[3].isAutoplay)
    queue.reconcile(with: manual + suggestions + [deliberate])
    let data = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 5))
    let restored = try JSONDecoder().decode(PlaybackBookmark.self, from: data).restore(
        using: manual + suggestions + [deliberate])
    #expect(restored.queue.entries == queue.entries && restored.position == 5)
}

@Test func clearQueueSuspensionPersistsUntilExplicitResumeOrNewCollection() throws {
    let first = track("First")
    let next = track("Next")
    var queue = PlaybackQueue()
    queue.startCollection([first], shuffled: false)
    let confirmed = queue
    let step0 = queue.clearKeepingCurrent(ifMatching: confirmed)
    #expect(step0)
    let data = try JSONEncoder().encode(PlaybackBookmark(queue: queue, position: 2))
    queue = try JSONDecoder().decode(PlaybackBookmark.self, from: data).restore(using: [first, next]).queue
    #expect(queue.autoplaySuspended)
    let step1 = !queue.continueWithAutoplay(next)
    #expect(step1)
    queue.resumeAutoplay()
    let step2 = queue.continueWithAutoplay(next)
    #expect(step2)
    let another = queue
    let step3 = queue.clearKeepingCurrent(ifMatching: another)
    #expect(step3)
    queue.startCollection([first], shuffled: false)
    #expect(!queue.autoplaySuspended)
}
