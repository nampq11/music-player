import Foundation
import PlayerCore
import SwiftUI

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.libraryDisplay) private var display
    @State private var creating = false
    @State private var name = ""

    private var compact: Bool { display.compactRows && !typeSize.isAccessibilitySize }
    private var coverSize: CGFloat { compact ? 36 : 44 }
    private var rowPadding: CGFloat { compact ? 2 : 5 }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                savedCollections
                    .padding(.bottom, 20)

                Text("Your playlists")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)

                if library.playlists.isEmpty {
                    Button(action: beginCreating) {
                        Label("Create your first playlist", systemImage: "plus")
                            .frame(minHeight: 44)
                    }
                } else {
                    if library.playlists.contains(where: { !$0.trackIDs.isEmpty }) {
                        CollectionPlaybackControls(collection: "Your playlists") {
                            library.songs(in: library.playlists)
                        }
                        .padding(.bottom, 8)
                    }
                    playlistRows
                }

                NavigationLink {
                    HistoryView()
                } label: {
                    HStack {
                        Label("Playback history", systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .padding(.top, 12)
            }
            .padding()
        }
        .buttonStyle(.plain)
        .navigationTitle("Playlists")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: beginCreating) { Label("New playlist", systemImage: "plus") }
            }
        }
        .alert("New Playlist", isPresented: $creating) {
            TextField("Playlist name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { _ = library.createPlaylist(named: name) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var savedCollections: some View {
        VStack(spacing: 0) {
            collectionRow(.favorites, symbol: "heart", count: library.favoriteIDs.count)
            Divider().accessibilityHidden(true)
            collectionRow(.recent, symbol: "clock", count: Set(library.history.lazy.map(\.trackID)).count)
        }
    }

    private func collectionRow(_ kind: CollectionKind, symbol: String, count: Int) -> some View {
        NavigationLink {
            SongCollection(kind: kind)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: coverSize, height: coverSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title).font(.body.weight(.medium))
                    Text(songCountLabel(count)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .padding(.vertical, rowPadding)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    private var playlistRows: some View {
        // Only look for real stored covers when they are visible.
        let artwork: [UUID: Track] =
            if display.showsArtwork {
                playlistArtwork()
            } else {
                [:]
            }
        return ForEach(library.playlists) { playlist in
            HStack(spacing: 4) {
                NavigationLink {
                    PlaylistDetail(id: playlist.id)
                } label: {
                    HStack(spacing: 12) {
                        if display.showsArtwork {
                            let cover = playlist.trackIDs.lazy.compactMap { artwork[$0] }.first
                            CoverArt(url: cover.flatMap { library.artworkURL(for: $0) }, placeholder: "music.note.list")
                                .frame(width: coverSize, height: coverSize)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).font(.body.weight(.medium))
                            Text(songCountLabel(playlist.trackIDs.count)).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                PlaylistActions(playlist: playlist)
            }
            .padding(.vertical, rowPadding)
            Divider().accessibilityHidden(true)
        }
    }

    private func playlistArtwork() -> [UUID: Track] {
        let wanted = Set(library.playlists.flatMap(\.trackIDs))
        guard !wanted.isEmpty else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: library.tracks.lazy.filter { $0.artworkAvailable == true && wanted.contains($0.id) }
                .map { ($0.id, $0) })
    }

    private func beginCreating() {
        name = ""
        creating = true
    }
}

private struct PlaylistDetail: View {
    let id: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryDisplay) private var display

    var body: some View {
        if let playlist = library.playlists.first(where: { $0.id == id }) {
            let songs = library.songs(in: [playlist])
            List {
                if !songs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            if display.showsArtwork {
                                let cover = songs.first { $0.artworkAvailable == true }
                                CoverArt(
                                    url: cover.flatMap { library.artworkURL(for: $0) }, placeholder: "music.note.list"
                                )
                                .frame(width: 64, height: 64)
                            }
                            Text(songCountLabel(songs.count))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        CollectionPlaybackControls(collection: playlist.name) { songs }
                    }
                    .listRowSeparator(.hidden)
                }
                NavigationLink {
                    PlaylistMembership(id: id)
                } label: {
                    Label("Manage songs", systemImage: "plus.circle")
                }
                if songs.isEmpty {
                    Text("No songs in this playlist.").foregroundStyle(.secondary)
                } else {
                    let move: (IndexSet, Int) -> Void = { library.moveTracks(in: id, fromOffsets: $0, toOffset: $1) }
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                        SongRow(track: track, playlistID: id) { playback.select(track, from: songs) }
                            .moveActions(index: index, count: songs.count, move: move)
                    }
                    .onMove(perform: move)
                }
            }
            .listStyle(.plain)
            .navigationTitle(playlist.name)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if songs.count > 1 { EditButton() }
                    PlaylistActions(playlist: playlist) { dismiss() }
                }
            }
        } else {
            ContentUnavailableView("Playlist unavailable", systemImage: "music.note.list")
        }
    }
}

private struct PlaylistActions: View {
    let playlist: Playlist
    var didDelete: () -> Void = {}
    @Environment(LibraryStore.self) private var library
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        Menu {
            if !playlist.trackIDs.isEmpty {
                QueueActions { library.songs(in: [playlist]) }
                Divider()
            }
            Button("Rename Playlist…", systemImage: "pencil") {
                name = playlist.name
                renaming = true
            }
            Button("Delete Playlist…", systemImage: "trash", role: .destructive) { deleting = true }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for \(playlist.name)")
        .alert("Rename Playlist", isPresented: $renaming) {
            TextField("Playlist name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { library.renamePlaylist(playlist.id, to: name) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog(
            "Delete “\(playlist.name)”?", isPresented: $deleting,
            titleVisibility: .visible
        ) {
            Button("Delete Playlist", role: .destructive) {
                library.deletePlaylist(playlist.id)
                if !library.playlists.contains(where: { $0.id == playlist.id }) { didDelete() }
            }
        } message: {
            Text("The songs will stay in your library.")
        }
    }
}

private struct PlaylistMembership: View {
    let id: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(\.libraryDisplay) private var display
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""

    var body: some View {
        let songs = SongOrder.title.sorted(library.tracks.filter { query.isEmpty || $0.matches(query) })
        Group {
            if let playlist = library.playlists.first(where: { $0.id == id }) {
                if library.tracks.isEmpty {
                    ContentUnavailableView(
                        "No music yet", systemImage: "music.note",
                        description: Text("Import music from the Library tab first."))
                } else if songs.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(songs) { track in
                        let included = playlist.trackIDs.contains(track.id)
                        Button {
                            if included {
                                library.removeTrack(track.id, from: id)
                            } else {
                                library.addTrack(track.id, to: id)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(track.title)
                                    Text(track.artist)
                                        .font(
                                            display.compactRows && !typeSize.isAccessibilitySize
                                                ? .caption : .subheadline
                                        )
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(included ? "Included" : "Not included")
                        .accessibilityHint(included ? "Removes from playlist" : "Adds to playlist")
                    }
                    .listStyle(.plain)
                }
            } else {
                ContentUnavailableView("Playlist unavailable", systemImage: "music.note.list")
            }
        }
        .navigationTitle("Manage songs")
        .searchable(text: $query, prompt: "Filter songs")
    }
}

struct HistoryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        let byID = Dictionary(uniqueKeysWithValues: library.tracks.map { ($0.id, $0) })
        Group {
            if library.history.isEmpty {
                ContentUnavailableView(
                    "No playback history", systemImage: "clock",
                    description: Text("Songs appear here after playback starts."))
            } else {
                List(library.history) { event in
                    if let track = byID[event.trackID] {
                        SongRow(track: track, subtitle: event.date.formatted(date: .abbreviated, time: .shortened)) {
                            playback.select(track, from: [track])
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Playback History")
    }
}
