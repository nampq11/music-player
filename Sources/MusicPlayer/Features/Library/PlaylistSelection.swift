import Foundation
import PlayerCore
import SwiftUI

/// A separate selection route keeps the original browse list, scroll position and playback queue intact.
struct SelectSongsForPlaylist: View {
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var request: SelectionRequest?
    @State private var finished = false

    private struct SelectionRequest: Identifiable {
        let id = UUID()
        let trackIDs: [UUID]
    }

    var body: some View {
        ScopedTrackSearch(tracks: tracks, membership: true) { _, scopes in
            List(scopes.results) { track in
                let included = selected.contains(track.id)
                Button {
                    if selected.remove(track.id) == nil { selected.insert(track.id) }
                } label: {
                    HStack {
                        Image(systemName: included ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(included ? Color.accentColor : Color.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: track.title)
                            Text(verbatim: track.artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(included ? .isSelected : [])
            }
            .overlay {
                if scopes.results.isEmpty {
                    ContentUnavailableView("No matching songs", systemImage: "music.note.list")
                }
            }
        }
        .onChange(of: tracks) { _, current in
            selected.formIntersection(current.lazy.map(\.id))
        }
        .navigationTitle("Select Songs")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add to Playlist…") {
                    // Commit the exact selection shown when the destination picker opened, in source order.
                    request = SelectionRequest(trackIDs: tracks.compactMap { selected.contains($0.id) ? $0.id : nil })
                }
                .disabled(selected.isEmpty)
                .accessibilityValue("\(songCountLabel(selected.count)) selected")
            }
        }
        .sheet(
            item: $request,
            onDismiss: { if finished { dismiss() } },
            content: { pending in
                PlaylistDestinationPicker(trackIDs: pending.trackIDs) { _ in
                    finished = true
                    request = nil
                }
            })
    }
}

struct PlaylistDestinationPicker: View {
    let trackIDs: [UUID]
    let didAdd: (String) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var creating = false
    @State private var name = ""
    @State private var saveError: String?

    var body: some View {
        let wanted = Set(trackIDs)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = library.playlists.filter { term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) }
        NavigationStack {
            List {
                if let saveError {
                    Section {
                        Label(saveError, systemImage: "exclamationmark.circle")
                            .accessibilityLabel("Could not add songs: \(saveError)")
                    }
                }
                Section {
                    Button("New Playlist…", systemImage: "plus") {
                        saveError = nil
                        name = ""
                        creating = true
                    }
                }
                Section {
                    if matches.isEmpty {
                        Text(term.isEmpty ? "No playlists yet." : "No matching playlists.").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { playlist in
                        let included = wanted.isSubset(of: playlist.trackIDs)
                        Button {
                            do {
                                try library.addTracks(trackIDs, to: playlist.id)
                                didAdd(playlist.name)
                            } catch {
                                saveError = error.localizedDescription
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(verbatim: playlist.name)
                                    Text(included ? "Already included" : songCountLabel(playlist.trackIDs.count))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if included { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(included)
                        .accessibilityHint(
                            included
                                ? "These songs are already in this playlist."
                                : "Add the selected songs to this playlist")
                    }
                } header: {
                    Text("Add \(songCountLabel(wanted.count)) to")
                } footer: {
                    Text("Existing songs are not added twice. Playback will not change.")
                }
            }
            .searchable(text: $query, prompt: "Find a destination playlist")
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .alert("New Playlist", isPresented: $creating) {
                TextField("Playlist name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create and Add") {
                    do {
                        try library.createPlaylist(named: name, adding: trackIDs)
                        didAdd(name.trimmingCharacters(in: .whitespacesAndNewlines))
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

        }
        .presentationDragIndicator(.visible)
    }
}
