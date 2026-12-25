import Foundation
import Testing

@testable import PlayerCore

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
