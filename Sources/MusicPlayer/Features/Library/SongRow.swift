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
    private var isCurrent: Bool { playback.currentTrack?.id == track.id }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 12) {
                    CoverArt(url: library.artworkURL(for: track))
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .fontWeight(isCurrent ? .semibold : .regular)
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
            .accessibilityValue(isCurrent ? "Current song" : "")
            Menu {
                Button {
                    playback.enqueue(track)
                } label: {
                    Label("Add to Queue", systemImage: "text.append")
                }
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

struct CoverArt: View {
    let url: URL?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            } else {
                Image(systemName: "music.note")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            guard let url else { return }
            // The store supplies a bounded, local thumbnail, not the original attachment.
            let data = await Task.detached(priority: .utility) { () -> Data? in
                guard
                    let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                    info.isRegularFile == true, info.isSymbolicLink != true,
                    let size = info.fileSize, size <= 2 * 1024 * 1024
                else { return nil }
                return try? Data(contentsOf: url)
            }.value
            guard !Task.isCancelled, let data else { return }
            image = UIImage(data: data)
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
