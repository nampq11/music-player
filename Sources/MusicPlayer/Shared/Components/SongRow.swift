import Foundation
import PlayerCore
import SwiftUI
import UIKit

struct SongRows: View {
    let tracks: [Track]
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        ForEach(tracks) { track in
            SongRow(track: track) { playback.select(track, from: tracks) }
        }
    }
}

struct SongRow: View {
    let track: Track
    var subtitle: String?
    var removeFromPlaylist: (() -> Void)?
    let play: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.libraryDisplay) private var display
    @Environment(\.editMode) private var editMode
    @State private var showingInformation = false
    @State private var confirmingRemoval = false
    @State private var choosingPlaylist = false
    @State private var notice: ActionNotice?

    private struct ActionNotice {
        let id = UUID()
        let message: String
    }

    private var isHidden: Bool { library.hiddenTrackIDs.contains(track.id) }

    private var isFavorite: Bool { library.favoriteIDs.contains(track.id) }

    private var compact: Bool { display.compactRows && !typeSize.isAccessibilitySize }

    var body: some View {
        let current = playback.currentTrack?.id == track.id
        let marker: String? =
            if current {
                playback.playbackRequested ? (playback.isPlaying ? "waveform" : "hourglass") : "pause.fill"
            } else {
                nil
            }
        let coverSize: CGFloat = compact ? 34 : 42
        let rowHeight: CGFloat = compact ? 44 : 50
        let duration = display.showsDuration ? timeString(track.duration) : nil
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 10) {
                    if display.showsArtwork {
                        CoverArt(url: library.artworkURL(for: track))
                            .frame(width: coverSize, height: coverSize)
                            .overlay(alignment: .bottomTrailing) {
                                if let marker {
                                    Image(systemName: marker)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color(uiColor: .systemBackground))
                                        .frame(width: 18, height: 18)
                                        .background(.primary, in: Circle())
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    VStack(alignment: .leading, spacing: compact ? 1 : 3) {
                        HStack(spacing: 5) {
                            Text(track.title)
                                .font(typeSize.isAccessibilitySize ? .body : .subheadline)
                                .fontWeight(current ? .semibold : .medium)
                                .foregroundStyle(
                                    current ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.primary)
                                )
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            if let marker, !display.showsArtwork {
                                Image(systemName: marker)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(verbatim: notice?.message ?? subtitle ?? track.artist)
                            .font(typeSize.isAccessibilitySize ? .subheadline : .caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        if let duration, typeSize.isAccessibilitySize {
                            Text(duration).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if let duration, !typeSize.isAccessibilitySize {
                        Text(duration).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.title), \(subtitle ?? track.artist)")
            .accessibilityValue(
                [
                    current ? "Current song" : nil, duration.map { "Duration \($0)" },
                    isHidden ? "Skipped in automatic play" : nil,
                ]
                .compactMap { $0 }.joined(separator: ", ")
            )
            .contextMenu {
                if editMode?.wrappedValue.isEditing != true { quickActions }
            }
            Menu {
                quickActions
                Button("Add to Playlist…", systemImage: "music.note.list") { choosingPlaylist = true }
                PinAction(target: .song(track.id))
                Button("Track Info", systemImage: "info.circle") { showingInformation = true }
                Divider()
                Button(role: .destructive) {
                    confirmingRemoval = true
                } label: {
                    if removeFromPlaylist != nil {
                        Label("Remove Playlist Entry…", systemImage: "minus.circle")
                    } else {
                        Label("Remove from Library…", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(track.title), \(subtitle ?? track.artist)")
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 12))
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if editMode?.wrappedValue.isEditing != true {
                playNext.tint(.indigo)
                appendToQueue.tint(.teal)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if editMode?.wrappedValue.isEditing != true {
                favoriteAction.tint(.pink)
                hideAction.tint(.gray)
            }
        }
        .sensoryFeedback(.success, trigger: notice?.id) { _, id in id != nil }
        .task(id: notice?.id) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            notice = nil
        }
        .sheet(isPresented: $choosingPlaylist) {
            PlaylistDestinationPicker(trackIDs: [track.id]) { name in
                choosingPlaylist = false
                announce("Added to \(name)")
            }
        }
        .sheet(isPresented: $showingInformation) {
            NavigationStack {
                AudioInformationView(trackID: track.id)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingInformation = false }
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "Remove “\(track.title)”?", isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            if let removeFromPlaylist {
                Button("Remove Entry", role: .destructive, action: removeFromPlaylist)
            } else {
                Button("Remove from Library", role: .destructive) { library.removeTrack(track.id) }
            }
        } message: {
            Text(
                removeFromPlaylist != nil
                    ? "Only this occurrence is removed. The song stays in your library."
                    : "This removes the app’s copy and its playlist entries. Your original file is not changed.")
        }
    }

    @ViewBuilder private var quickActions: some View {
        playNext
        appendToQueue
        favoriteAction
        hideAction
    }

    private var playNext: some View {
        Button("Play Next", systemImage: "text.insert") {
            playback.enqueue([track], at: .next)
            announce("Queued next")
        }
    }

    private var appendToQueue: some View {
        Button("Add to Queue", systemImage: "text.append") {
            playback.enqueue([track], at: .last)
            announce("Added to end of queue")
        }
    }

    private var favoriteAction: some View {
        Button(
            isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "heart.slash" : "heart"
        ) {
            let wasFavorite = isFavorite
            library.toggleFavorite(track.id)
            if isFavorite != wasFavorite { announce(isFavorite ? "Added to Favorites" : "Removed from Favorites") }
        }
    }

    private var hideAction: some View {
        Button(
            isHidden ? "Allow in Shuffle & Autoplay" : "Skip in Shuffle & Autoplay",
            systemImage: isHidden ? "eye" : "eye.slash"
        ) {
            let desired = !isHidden
            library.setHidden(desired, trackID: track.id)
            if isHidden == desired { announce(desired ? "Skipped in automatic play" : "Restored to automatic play") }
        }
    }

    private func announce(_ message: String) {
        notice = ActionNotice(message: message)
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: message) }
    }
}
