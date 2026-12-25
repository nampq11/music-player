import Foundation
import PlayerCore
import SwiftUI

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                featuredCollections
                    .padding(.bottom, 24)

                Text("Your playlists")
                    .font(.title2.bold())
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
                        Text("Playback history")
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

    private var featuredCollections: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            collectionCard(.favorites, symbol: "heart", count: library.favoriteIDs.count, color: .tint)
            collectionCard(
                .recent, symbol: "clock", count: Set(library.history.lazy.map(\.trackID)).count, color: .teal)
        }
    }

    private func collectionCard(_ kind: CollectionKind, symbol: String, count: Int, color: some ShapeStyle) -> some View
    {
        NavigationLink {
            SongCollection(kind: kind)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Spacer(minLength: 12)
                Text(kind.title).font(.headline)
                Text(songCountLabel(count)).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .padding(14)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityElement(children: .combine)
        }
    }

    private var playlistRows: some View {
        // Avoid indexing the whole library on every render; only playlist tracks can supply a cover.
        let wanted = Set(library.playlists.flatMap(\.trackIDs))
        let artwork = Dictionary(
            uniqueKeysWithValues: library.tracks.lazy.filter { $0.artworkAvailable == true && wanted.contains($0.id) }
                .map { ($0.id, $0) })
        return ForEach(library.playlists) { playlist in
            HStack(spacing: 4) {
                NavigationLink {
                    PlaylistDetail(id: playlist.id)
                } label: {
                    let cover = playlist.trackIDs.lazy.compactMap { artwork[$0] }.first
                    HStack(spacing: 12) {
                        CoverArt(url: cover.flatMap { library.artworkURL(for: $0) }, placeholder: "music.note.list")
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).font(.headline)
                            Text(songCountLabel(playlist.trackIDs.count)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                PlaylistActions(playlist: playlist)
            }
            .padding(.vertical, 6)
            Divider().accessibilityHidden(true)
        }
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
    var body: some View {
        if let playlist = library.playlists.first(where: { $0.id == id }) {
            let songs = library.songs(in: [playlist])
            List {
                if !songs.isEmpty {
                    CollectionPlaybackControls(collection: playlist.name) { songs }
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
                                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(included ? "Included" : "Not included")
                        .accessibilityHint(included ? "Removes from playlist" : "Adds to playlist")
                    }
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
