import Foundation
import PlayerCore
import SwiftUI

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @State private var creating = false
    @State private var name = ""

    var body: some View {
        List {
            SavedCollections()
            Section("Your playlists") {
                if library.playlists.isEmpty {
                    Button {
                        beginCreating()
                    } label: {
                        Label("Create your first playlist", systemImage: "plus")
                    }
                } else {
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetail(id: playlist.id)
                        } label: {
                            LabeledContent(playlist.name, value: "\(playlist.trackIDs.count)")
                                .accessibilityLabel("\(playlist.name), \(playlist.trackIDs.count) songs")
                        }
                    }
                }
            }
        }
        .navigationTitle("Playlists")
        .toolbar {
            Button(action: beginCreating) { Label("New playlist", systemImage: "plus") }
        }
        .alert("New Playlist", isPresented: $creating) {
            TextField("Playlist name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { _ = library.createPlaylist(named: name) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        if let playlist = library.playlists.first(where: { $0.id == id }) {
            let byID = Dictionary(uniqueKeysWithValues: library.tracks.map { ($0.id, $0) })
            let songs = playlist.trackIDs.compactMap { byID[$0] }
            List {
                NavigationLink {
                    PlaylistMembership(id: id)
                } label: {
                    Label("Manage songs", systemImage: "plus.circle")
                }
                if songs.isEmpty {
                    Text("No songs in this playlist.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                        SongRow(track: track, playlistID: id) { playback.select(track, from: songs) }
                            .moveActions(index: index, count: songs.count) { source, destination in
                                library.moveTracks(in: id, fromOffsets: source, toOffset: destination)
                            }
                    }
                    .onMove { source, destination in
                        library.moveTracks(in: id, fromOffsets: source, toOffset: destination)
                    }
                }
            }
            .navigationTitle(playlist.name)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if songs.count > 1 { EditButton() }
                    Menu {
                        Button {
                            name = playlist.name
                            renaming = true
                        } label: {
                            Label("Rename Playlist…", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            deleting = true
                        } label: {
                            Label("Delete Playlist…", systemImage: "trash")
                        }
                    } label: {
                        Label("Playlist actions", systemImage: "ellipsis.circle")
                    }
                }
            }
            .alert("Rename Playlist", isPresented: $renaming) {
                TextField("Playlist name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { library.renamePlaylist(id, to: name) }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog(
                "Delete “\(playlist.name)”?", isPresented: $deleting,
                titleVisibility: .visible
            ) {
                Button("Delete Playlist", role: .destructive) {
                    library.deletePlaylist(id)
                    if !library.playlists.contains(where: { $0.id == id }) { dismiss() }
                }
            } message: {
                Text("The songs will stay in your library.")
            }
        } else {
            ContentUnavailableView("Playlist unavailable", systemImage: "music.note.list")
        }
    }
}

private struct PlaylistMembership: View {
    let id: UUID
    @Environment(LibraryStore.self) private var library
    @State private var query = ""

    var body: some View {
        let songs = SongOrder.title.sorted(
            library.tracks.filter { track in
                query.isEmpty
                    || [track.title, track.artist, track.album].contains { $0.localizedCaseInsensitiveContains(query) }
            })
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
