import Foundation
import PlayerCore
import SwiftUI

struct PlaybackQueueView: View {
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        let entries = playback.queue.entries
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "Your queue is empty", systemImage: "list.bullet",
                    description: Text("Play a song or choose Add to Queue from a song’s actions."))
            } else {
                List {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        let current = entry.id == playback.queue.currentEntryID
                        Button {
                            playback.selectEntry(entry.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: current ? "waveform" : "music.note")
                                    .frame(width: 24)
                                    .foregroundStyle(current ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.track.title)
                                    Text(entry.track.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(current ? "Current song" : "")
                        .moveActions(
                            index: index, count: entries.count, move: playback.moveQueue(fromOffsets:toOffset:))
                    }
                    .onMove(perform: playback.moveQueue(fromOffsets:toOffset:))
                    .onDelete { offsets in playback.removeEntries(offsets.map { entries[$0].id }) }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Playback Queue")
        .toolbar {
            if !entries.isEmpty { EditButton() }
        }
    }
}

struct SleepTimerMenu: View {
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        Menu {
            if let deadline = playback.sleepDeadline {
                Text("Stops at \(deadline.formatted(date: .omitted, time: .shortened))")
                Button("Turn Off", role: .destructive) { playback.setSleepTimer(minutes: nil) }
                Divider()
            }
            ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { playback.setSleepTimer(minutes: minutes) }
            }
        } label: {
            if let deadline = playback.sleepDeadline {
                Label("Until \(deadline.formatted(date: .omitted, time: .shortened))", systemImage: "moon.fill")
            } else {
                Label("Sleep Timer", systemImage: "moon")
            }
        }
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(
            playback.sleepDeadline.map {
                "Stops at \($0.formatted(date: .omitted, time: .shortened))"
            } ?? "Off")
    }
}

struct AudioInformationView: View {
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        List {
            if let track = playback.currentTrack {
                Section("Source") {
                    LabeledContent("File type", value: track.format)
                    LabeledContent("Codec", value: track.codec ?? "Not reported")
                    LabeledContent("Sample rate", value: rateText(track.sampleRate))
                    if let channels = track.channels {
                        LabeledContent("Channels", value: String(channels))
                    }
                    if let bits = track.bitDepth {
                        LabeledContent("Bit depth", value: "\(bits) bits")
                    }
                    LabeledContent("Duration", value: timeString(track.duration))
                    LabeledContent(
                        "File size",
                        value: ByteCountFormatter.string(
                            fromByteCount: track.byteCount, countStyle: .file
                        ))
                }
                Section {
                    LabeledContent(
                        "Session sample rate",
                        value: playback.outputSampleRate == nil
                            ? "Inactive or unavailable" : rateText(playback.outputSampleRate))
                } header: {
                    Text("Output")
                } footer: {
                    Text(
                        "iOS negotiates this rate with the active route. A matching source and session rate does not establish bit-perfect output."
                    )
                }
            } else {
                Text("Select a song to see its audio information.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Audio Information")
    }

    private func rateText(_ rate: Double?) -> String {
        guard let rate, rate.isFinite, rate > 0 else { return "Not reported" }
        return "\(rate.formatted(.number.precision(.fractionLength(0...2)))) Hz"
    }
}

struct SettingsView: View {
    @Environment(LibraryStore.self) private var library
    @State private var confirmingClear = false

    var body: some View {
        List {
            Section("Playback") {
                SleepTimerMenu()
                NavigationLink("Playback Queue") { PlaybackQueueView() }
                NavigationLink("Audio Information") { AudioInformationView() }
            }
            Section {
                LabeledContent("Songs", value: String(library.tracks.count))
                LabeledContent("Playlists", value: String(library.playlists.count))
            } header: {
                Text("Local library")
            } footer: {
                Text(
                    "Music is copied from Files without re-encoding. The player does not require an account or a streaming service."
                )
            }
            Section("Listening history") {
                Button("Clear Playback History…", role: .destructive) { confirmingClear = true }
                    .disabled(library.history.isEmpty)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog(
            "Clear playback history?", isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) { library.clearHistory() }
        } message: {
            Text("This also clears Recently Played. Your music, playlists, and favorites are not changed.")
        }
    }
}
