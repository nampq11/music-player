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
