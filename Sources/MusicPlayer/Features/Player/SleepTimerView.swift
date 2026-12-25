import Foundation
import PlayerCore
import SwiftUI

struct SleepTimerStatus: View {
    let timer: SleepTimer

    var body: some View {
        switch timer {
        case .off: Text("Off")
        case .endOfTrack: Text("End of Current Track")
        case .countdown(let deadline):
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let remaining = max(Duration.zero, ContinuousClock.now.duration(to: deadline)).components
                let seconds = Double(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0)
                Text("\(timeString(seconds)) remaining").monospacedDigit()
            }
        }
    }
}

struct SleepTimerView: View {
    @Environment(PlaybackService.self) private var playback
    @State private var customMinutes = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Timer") { SleepTimerStatus(timer: playback.sleepTimer) }
                if playback.sleepTimer != .off {
                    Button("Turn Off Timer") { playback.setSleepTimer(.off) }
                }
            }
            Section("Stop After") {
                ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                    Button("\(minutes) minutes") { startCountdown(minutes) }
                }
                TextField("Custom minutes (1–1440)", text: $customMinutes)
                    .keyboardType(.numberPad)
                Button("Start Custom Timer") {
                    if let minutes = enteredMinutes { startCountdown(minutes) }
                }
                .disabled(enteredMinutes == nil)
            }
            Section {
                Button("End of Current Track") {
                    if let entryID = playback.sleepTimerTargetID {
                        playback.setSleepTimer(.endOfTrack(entryID: entryID))
                    }
                }
                .disabled(playback.sleepTimerTargetID == nil)
            } footer: {
                Text(
                    "Stops before the next song, even with Repeat or Autoplay. Choosing another song cancels this option."
                )
            }
        }
        .navigationTitle("Sleep Timer")
    }

    private var enteredMinutes: Int? {
        guard let value = Int(customMinutes.trimmingCharacters(in: .whitespacesAndNewlines)),
            SleepTimer.minuteRange.contains(value)
        else { return nil }
        return value
    }

    private func startCountdown(_ minutes: Int) {
        if let timer = SleepTimer(minutes: minutes) { playback.setSleepTimer(timer) }
    }
}
