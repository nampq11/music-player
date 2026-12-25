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
    var playlistID: UUID?
    let play: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingRemoval = false
    @State private var creatingPlaylist = false
    @State private var playlistName = ""

    private var isFavorite: Bool { library.favoriteIDs.contains(track.id) }

    var body: some View {
        let current = playback.currentTrack?.id == track.id
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 12) {
                    CoverArt(url: library.artworkURL(for: track))
                        .frame(width: 46, height: 46)
                        .overlay(alignment: .bottomTrailing) {
                            if current {
                                Image(systemName: "waveform")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .padding(3)
                                    .background(.background, in: Circle())
                                    .accessibilityHidden(true)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .fontWeight(current ? .semibold : .regular)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        Text(subtitle ?? track.artist)
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                    Spacer(minLength: 4)
                    if !typeSize.isAccessibilitySize {
                        Text(timeString(track.duration))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(track.title), \(subtitle ?? track.artist)")
            .accessibilityValue(current ? "Current song" : "")
            Menu {
                QueueActions { [track] }
                Button {
                    library.toggleFavorite(track.id)
                } label: {
                    Label(
                        isFavorite ? "Remove from Favorites" : "Add to Favorites",
                        systemImage: isFavorite ? "heart.slash" : "heart")
                }
                Menu {
                    ForEach(library.playlists) { playlist in
                        Button {
                            library.addTrack(track.id, to: playlist.id)
                        } label: {
                            if playlist.trackIDs.contains(track.id) {
                                Label(playlist.name, systemImage: "checkmark")
                            } else {
                                Text(playlist.name)
                            }
                        }
                        .disabled(playlist.trackIDs.contains(track.id))
                    }
                    Button {
                        playlistName = ""
                        creatingPlaylist = true
                    } label: {
                        Label("New Playlist…", systemImage: "plus")
                    }
                } label: {
                    Label("Add to Playlist", systemImage: "music.note.list")
                }
                Divider()
                if let playlistID {
                    Button(role: .destructive) {
                        library.removeTrack(track.id, from: playlistID)
                    } label: {
                        Label("Remove from Playlist", systemImage: "minus.circle")
                    }
                } else {
                    Button(role: .destructive) {
                        confirmingRemoval = true
                    } label: {
                        Label("Remove from Library…", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(track.title)")
        }
        .padding(.leading, 6)
        .padding(.vertical, 4)
        .background {
            if current {
                RoundedRectangle(cornerRadius: 12).fill(.tint.opacity(0.12))
            }
        }
        .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
        .confirmationDialog(
            "Remove “\(track.title)”?", isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove from Library", role: .destructive) { library.removeTrack(track.id) }
        } message: {
            Text("This removes the app’s copy and its playlist entries. Your original file is not changed.")
        }
        .alert("New Playlist", isPresented: $creatingPlaylist) {
            TextField("Playlist name", text: $playlistName)
            Button("Cancel", role: .cancel) {}
            Button("Create and Add") {
                if let id = library.createPlaylist(named: playlistName) {
                    library.addTrack(track.id, to: id)
                }
            }
            .disabled(playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

struct QueueActions: View {
    let tracks: () -> [Track]
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        Button("Play Next", systemImage: "text.insert") {
            playback.enqueue(tracks(), at: .next)
        }
        Button("Play Last", systemImage: "text.append") {
            playback.enqueue(tracks(), at: .last)
        }
    }
}

struct CoverArt: View {
    let url: URL?
    var placeholder = "music.note"
    @State private var thumbnail: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            Rectangle().fill(.tint.opacity(0.11))
            if let thumbnail, url == thumbnail.url {
                Image(uiImage: thumbnail.image)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            } else {
                GeometryReader { bounds in
                    let side = min(bounds.size.width, bounds.size.height) * 0.4
                    Image(systemName: placeholder)
                        .resizable()
                        .scaledToFit()
                        .frame(width: side, height: side)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else {
                thumbnail = nil
                return
            }
            guard thumbnail?.url != url else { return }
            thumbnail = nil
            // Only decode the store’s bounded, local thumbnail, never the original attachment.
            let read = Task.detached(priority: .utility) {
                Task.isCancelled ? nil : LibraryStorage.artworkData(at: url)
            }
            let data = await withTaskCancellationHandler {
                await read.value
            } onCancel: {
                read.cancel()
            }
            guard !Task.isCancelled, let data, let image = UIImage(data: data) else { return }
            thumbnail = (url, image)
        }
    }
}

func timeString(_ interval: Double) -> String {
    guard interval.isFinite, interval >= 0, interval < Double(Int.max) else { return "0:00" }
    let seconds = Int(interval)
    let tail = String(format: "%02d", seconds % 60)
    if seconds >= 3600 {
        return "\(seconds / 3600):" + String(format: "%02d", seconds / 60 % 60) + ":\(tail)"
    }
    return "\(seconds / 60):\(tail)"
}

extension View {
    /// Offer the same move as the native drag handle without requiring a drag gesture.
    func moveActions(index: Int, count: Int, move: @escaping (IndexSet, Int) -> Void) -> some View {
        accessibilityActions {
            if index > 0 {
                Button("Move earlier") { move(IndexSet(integer: index), index - 1) }
            }
            if index + 1 < count {
                Button("Move later") { move(IndexSet(integer: index), index + 2) }
            }
        }
    }
}
