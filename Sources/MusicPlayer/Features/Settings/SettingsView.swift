import Foundation
import PlayerCore
import SwiftUI

struct SettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @State private var confirmingClear = false

    var body: some View {
        List {
            Section {
                Picker(
                    "Shuffle style",
                    selection: Binding(get: { playback.shuffleMode }, set: { playback.setShuffleMode($0) })
                ) {
                    Text("Standard").tag(ShuffleMode.standard)
                    Text("Fresh").tag(ShuffleMode.fresh)
                }
                NavigationLink {
                    SleepTimerView()
                } label: {
                    LabeledContent("Sleep Timer") { SleepTimerStatus(timer: playback.sleepTimer) }
                }
                Toggle(isOn: Binding(get: { playback.autoplayEnabled }, set: playback.setAutoplay)) {
                    Text("Local Autoplay")
                    Text("When the queue finishes, suggest another song from this library.")
                }
                NavigationLink("Playback Queue") { PlaybackQueueView() }
                NavigationLink("Audio Information") { AudioInformationView() }
            } header: {
                Text("Playback")
            } footer: {
                if playback.shuffleMode == .fresh {
                    Text(
                        "Your next shuffle favors songs outside your last \(ShufflePolicy.historyWindow) recorded plays."
                    )
                }
            }
            Section {
                Picker(
                    "Playback mode",
                    selection: Binding(
                        get: { playback.playbackMode },
                        set: { playback.setPlaybackMode($0) }
                    )
                ) {
                    Text("Direct Playback").tag(PlaybackMode.direct)
                    Text("Enhanced Playback").tag(PlaybackMode.enhanced)
                }
                Picker(
                    "ReplayGain",
                    selection: Binding(
                        get: { playback.replayGainMode },
                        set: { playback.setReplayGainMode($0) }
                    )
                ) {
                    Text("Off").tag(ReplayGainMode.off)
                    Text("Track").tag(ReplayGainMode.track)
                    Text("Album").tag(ReplayGainMode.album)
                }
                .disabled(playback.playbackMode == .direct)
                if library.isRefreshingReplayGain {
                    ProgressView("Refreshing ReplayGain tags…")
                } else if library.tracks.contains(where: { $0.replayGain == nil }) {
                    Button("Refresh ReplayGain Tags") { Task { await library.refreshReplayGainTags() } }
                }
            } header: {
                Text("Audio processing")
            } footer: {
                if playback.playbackMode == .direct {
                    Text(
                        "Direct Playback bypasses optional audio processing. Your ReplayGain selection is remembered for Enhanced Playback."
                    )
                } else {
                    Text(
                        "ReplayGain reduces louder tagged songs without boosting quieter songs. Falls back to the other gain or full player volume. Off disables ReplayGain."
                    )
                }
            }
            Section {
                LabeledContent("Songs", value: String(library.tracks.count))
                LabeledContent("Playlists", value: String(library.playlists.count))
                NavigationLink("Library Display") { LibraryDisplaySettingsView() }
                NavigationLink("Library Storage") { LibraryStorageView() }
                NavigationLink("Skipped Songs") { SkippedSongsView() }
                if library.isRefreshingAlbumTags {
                    ProgressView("Refreshing track details…")
                } else if library.tracks.contains(where: {
                    $0.albumTags == nil || $0.descriptiveTags == nil || $0.credits == nil
                }) {
                    Button("Refresh Track Details") { Task { await library.refreshAlbumTags() } }
                }
            } header: {
                Text("Local library")
            } footer: {
                Text(
                    "Music is copied from Files without re-encoding. The player does not require an account or a streaming service."
                )
            }
            Section {
                NavigationLink("Library Backup") { LibraryBackupView() }
            }
            Section("Listening history") {
                PrivateListeningToggle()
                NavigationLink("Listening Overview & Recap") { ListeningOverviewView() }
                NavigationLink("Playback History") { HistoryView() }
                Button("Clear Playback History…", role: .destructive) { confirmingClear = true }
                    .disabled(library.history.isEmpty && library.listeningTotals.isEmpty)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog(
            "Clear playback history?", isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                playback.endListeningParticipation()
                library.clearHistory()
            }
        } message: {
            Text(
                "This erases every recorded start and measured duration, including Recap, Top Tracks and Recently Played. Your songs, ordinary playlists, favorites and queue are not changed."
            )
        }
    }
}
