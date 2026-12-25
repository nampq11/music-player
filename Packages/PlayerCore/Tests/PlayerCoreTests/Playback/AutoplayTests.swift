import Foundation
import Testing

@testable import PlayerCore

@Test func recommendationsAreBoundedLocalDeterministicAndExcludeSkipsHiddenAndUnknownAffinity() throws {
    let seed = try collectionTrack(1, "Seed", artist: "A", genre: "Soul")
    let same = try collectionTrack(2, "Both", artist: "A", genre: "Soul")
    let sameOld = try collectionTrack(3, "Both, fresh", artist: "A", genre: "Soul")
    let artist = try collectionTrack(4, "Artist", artist: "A")
    let genre = try collectionTrack(5, "Genre", genre: "Soul")
    let hidden = try collectionTrack(6, "Hidden favorite", artist: "A", genre: "Soul")
    let unknown = try collectionTrack(7, "No tags")
    let library = ListeningLibrary(
        tracks: [genre, hidden, artist, same, unknown, seed, sameOld],
        favoriteIDs: [hidden.id],
        totals: [same.id: ListeningTotal(plays: 1, lastPlayed: Date(timeIntervalSince1970: 1))])
    #expect(try library.autoplayCandidates(after: seed, excluding: [hidden.id]) == [sameOld, same, artist])
    #expect(
        try library.autoplayCandidates(after: seed, excluding: [hidden.id, same.id, sameOld.id, artist.id]) == [
            genre, unknown,
        ])
    // The importer placeholder is not an artist signal. A real favorite outranks unrelated untagged music.
    #expect(try library.autoplayCandidates(after: unknown, excluding: []).first == hidden)
    #expect(
        try ListeningLibrary(tracks: [seed], favoriteIDs: [], totals: [:]).autoplayCandidates(
            after: seed, excluding: []
        ).isEmpty)
}

@Test func naturalAutoplayNeverGrowsTheQueueOrOverridesManualOccurrencesOrRepeat() throws {
    let manual = [queueTrack("A"), queueTrack("B"), queueTrack("C")]
    let suggestions = [queueTrack("First suggestion"), queueTrack("Second suggestion")]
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
    let deliberate = queueTrack("Queued manually")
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
    let first = queueTrack("First")
    let next = queueTrack("Next")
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
