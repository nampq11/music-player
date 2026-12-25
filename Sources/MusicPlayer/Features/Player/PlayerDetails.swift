import Foundation
import PlayerCore
import SwiftUI

struct PlaybackQueueView: View {
    @Environment(PlaybackService.self) private var playback
    @State private var editMode = EditMode.inactive
    @State private var showingEarlier = false
    @State private var queueToClear: PlaybackQueue?

    var body: some View {
        let entries = playback.queue.entries
        Group {
            if let current = playback.queue.currentIndex {
                List {
                    if editMode.isEditing {
                        Section {
                            // Only the full queue has the same move offsets as PlaybackQueue.
                            let indexed = entries.indices.lazy.map { (index: $0, entry: entries[$0]) }
                            ForEach(indexed, id: \.entry.id) { index, entry in
                                QueueRow(entry: entry, isCurrent: current == index, showsCurrentMarker: true)
                                    .moveActions(
                                        index: index, count: entries.count,
                                        move: playback.moveQueue(fromOffsets:toOffset:))
                            }
                            .onMove(perform: playback.moveQueue(fromOffsets:toOffset:))
                            .onDelete { offsets in playback.removeEntries(offsets.map { entries[$0].id }) }
                        } header: {
                            editHeader("Queue Order")
                        }
                    } else {
                        Section("Now Playing") {
                            browsingRow(entries[current], current: true)
                                .padding(10)
                                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        }
                        if current > 0 {
                            Section {
                                DisclosureGroup("Earlier in Queue (\(current))", isExpanded: $showingEarlier) {
                                    ForEach(entries[..<current]) { entry in browsingRow(entry) }
                                }
                            }
                        }
                        let upcoming = entries.dropFirst(current + 1)
                        Section {
                            if upcoming.isEmpty {
                                Text(emptyTailMessage).foregroundStyle(.secondary)
                            } else {
                                ForEach(upcoming) { entry in browsingRow(entry) }
                            }
                        } header: {
                            editHeader("Up Next")
                        } footer: {
                            QueueTimeRemaining(
                                upcomingCount: upcoming.count, upcomingDuration: playback.queue.upcomingDuration)
                        }
                    }
                }
                .environment(\.editMode, $editMode)
                .listStyle(.plain)
            } else {
                ContentUnavailableView(
                    "Your queue is empty", systemImage: "list.bullet",
                    description: Text("Choose Play Next or Play Last from a song, album or playlist."))
            }
        }
        .navigationTitle("Queue")
        .modifier(QueueUndoToolbar())
        .toolbar {
            if playback.queue.currentEntryID != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Clear Queue…", systemImage: "clear", role: .destructive) {
                            queueToClear = playback.queue
                        }
                    } label: {
                        Label("Queue options", systemImage: "ellipsis")
                    }
                }
            }
        }
        .confirmationDialog(
            "Clear the queue?",
            isPresented: Binding(get: { queueToClear != nil }, set: { if !$0 { queueToClear = nil } }),
            titleVisibility: .visible, presenting: queueToClear
        ) { confirmed in
            Button("Clear Queue", role: .destructive) { playback.clearQueue(confirmed: confirmed) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "Earlier and upcoming songs will be removed. The current song keeps its position and play or pause state. Your library and playlists are not changed."
            )
        }
    }

    private var emptyTailMessage: LocalizedStringKey {
        switch playback.queue.repeatMode {
        case .off:
            playback.autoplayEnabled && !playback.autoplaySuspended
                ? "Autoplay will look for another local song." : "No more songs in the queue."
        case .all: "The queue will repeat from the beginning."
        case .one: "This song will repeat."
        }
    }

    private func editHeader(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button {
                editMode = editMode.isEditing ? .inactive : .active
            } label: {
                Text(editMode.isEditing ? "Finish Editing" : "Edit")
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(editMode.isEditing ? "Finish editing the queue" : "Edit queue order")
        }
        .textCase(nil)
    }

    private func browsingRow(_ entry: QueueEntry, current: Bool = false) -> some View {
        HStack(spacing: 4) {
            QueueRow(entry: entry, isCurrent: current)
            if current {
                Button {
                    guard playback.queue.currentEntryID == entry.id else { return }
                    playback.toggle()
                } label: {
                    Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.playbackRequested ? "Pause current song" : "Play current song")
            }
            Menu {
                Button("Remove from Queue", systemImage: "minus.circle", role: .destructive) {
                    playback.removeEntries([entry.id])
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Queue actions for \(entry.track.title)")
        }
        .swipeActions {
            Button(role: .destructive) {
                playback.removeEntries([entry.id])
            } label: {
                Label("Remove", systemImage: "minus.circle")
            }
        }
    }
}

/// Only this footer observes playhead ticks; the upcoming duration is calculated when the queue view changes.
private struct QueueTimeRemaining: View {
    let upcomingCount: Int
    let upcomingDuration: TimeInterval
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        let currentRemainder = max(0, playback.duration - playback.position)
        if playback.queue.repeatMode == .one {
            Text("\(timeString(currentRemainder)) left in this song · Repeat One")
        } else {
            Text(
                "\(songCountLabel(upcomingCount)) up next · \(timeString(currentRemainder + upcomingDuration)) left this pass"
            )
        }
    }
}

private struct QueueRow: View {
    let entry: QueueEntry
    let isCurrent: Bool
    var showsCurrentMarker = false
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button {
            playback.selectEntry(entry.id)
        } label: {
            HStack(spacing: 12) {
                CoverArt(url: library.artworkURL(for: entry.track))
                    .frame(width: isCurrent ? 56 : 44, height: isCurrent ? 56 : 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: entry.track.title).font(isCurrent ? .headline : .subheadline.weight(.medium))
                    Text(verbatim: entry.track.artist).font(typeSize.isAccessibilitySize ? .subheadline : .caption)
                        .foregroundStyle(.secondary)
                    if entry.isAutoplay {
                        Label("Autoplay", systemImage: "infinity").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if isCurrent, showsCurrentMarker, !typeSize.isAccessibilitySize {
                    Image(systemName: "waveform")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isCurrent ? "Current song" : "")
    }
}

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

struct AudioInformationView: View {
    let trackID: UUID?
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    init(trackID: UUID? = nil) {
        self.trackID = trackID
    }

    private var selectedTrack: Track? {
        guard let id = trackID ?? playback.currentTrack?.id else { return nil }
        return library.tracks.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let song = selectedTrack {
                List {
                    Section {
                        trackHeader(song)
                            .padding(.vertical, 8)
                            .listRowSeparator(.hidden)
                    }
                    Section("Source File") {
                        LabeledContent("Album", value: song.album)
                        LabeledContent("Container", value: AudioPropertyText.reportedName(song.format))
                        LabeledContent("Codec", value: AudioPropertyText.reportedName(song.codec))
                        LabeledContent("Encoding", value: song.sourceEncoding?.rawValue ?? "Unknown")
                        LabeledContent("Sample rate", value: AudioPropertyText.sampleRate(song.sampleRate))
                        LabeledContent("Channels", value: song.channels.map(String.init) ?? "Unknown")
                        LabeledContent("Bit depth", value: song.bitDepth.map { "\($0) bits" } ?? "Unknown")
                        LabeledContent("Estimated bitrate", value: AudioPropertyText.bitrate(song.estimatedBitrate))
                        LabeledContent("Duration", value: timeString(song.duration))
                        LabeledContent(
                            "File size",
                            value: ByteCountFormatter.string(fromByteCount: song.byteCount, countStyle: .file))
                        LabeledContent(
                            "Storage", value: library.fileURL(for: song) == nil ? "Unavailable" : "On device")
                    }
                    if let current = playback.currentTrack, current.id == song.id {
                        outputSection
                        Section {
                            LabeledContent(
                                "Mode",
                                value: playback.playbackMode == .direct ? "Direct Playback" : "Enhanced Playback")
                            LabeledContent(
                                "ReplayGain",
                                value: AudioPropertyText.replayGain(
                                    mode: playback.playbackMode, selection: playback.replayGainMode,
                                    tags: current.replayGain))
                        } header: {
                            Text("Player Processing")
                        } footer: {
                            Text(
                                "These are settings for this song, not measured output levels. Fermata applies no EQ or crossfade."
                            )
                        }
                    } else {
                        Section("Playback") {
                            Text("This is not the current song. Its output route and player processing are not shown.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)
            } else {
                ContentUnavailableView(
                    trackID == nil ? "No song selected" : "Song unavailable", systemImage: "music.note",
                    description: Text(
                        trackID == nil
                            ? "Select a song to see its audio information."
                            : "This song is no longer in your library."))
            }
        }
        .navigationTitle("Track Info")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func trackHeader(_ song: Track) -> some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            CoverArt(url: library.artworkURL(for: song))
                .frame(width: 80, height: 80)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: song.title).font(.title3.weight(.semibold))
                Text(verbatim: song.artist).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var outputSection: some View {
        Section {
            if let output = playback.activeOutput {
                LabeledContent("Route", value: output.route)
                LabeledContent("Session sample rate", value: AudioPropertyText.sampleRate(output.sampleRate))
                LabeledContent("Output channels", value: output.channels > 0 ? String(output.channels) : "Unknown")
            } else {
                Text("No active playback session. Play this song to see its output route.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Audio Output")
        } footer: {
            Text(
                "iOS reports session settings, not the Bluetooth codec or the DAC’s final bit depth. A lossless file or matching sample rates do not establish bit-perfect output."
            )
        }
    }
}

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
                    ProgressView("Refreshing album details…")
                } else if library.tracks.contains(where: { $0.albumTags == nil || $0.descriptiveTags == nil }) {
                    Button("Refresh Album Details") { Task { await library.refreshAlbumTags() } }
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
