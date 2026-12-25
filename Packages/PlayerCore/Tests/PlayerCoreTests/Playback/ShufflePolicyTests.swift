import Foundation
import Testing

@testable import PlayerCore

private struct ShuffleTestRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}

@Test func freshShuffleReducesRecentStartsAcrossSeededCycles() {
    let songs = (0..<100).map { queueTrack("Song \($0)") }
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
    let songs = (0..<40).map { queueTrack("Song \($0)") }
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
    let a = queueTrack("A")
    let b = queueTrack("B")
    let c = queueTrack("C")
    let d = queueTrack("D")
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
    let a = queueTrack("A")
    let b = queueTrack("B")
    let hidden = queueTrack("Hidden")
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
