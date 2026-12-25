import Foundation
import Testing

@testable import PlayerCore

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
    let song = queueTrack("Repeated")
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
