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
            List {
                if !scopes.results.isEmpty {
                    Button("Select All \(scopes.results.count) Results") {
                        selected.formUnion(scopes.results.lazy.map(\.id))
                    }
                }
                ForEach(scopes.results) { track in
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

/// The source membership is captured with the request. A changed source or destination invalidates its preview.
struct PlaylistTransfer {
    let source: Playlist
    let selected: Set<UUID>
    let moving: Bool
}

struct PlaylistDestinationPicker: View {
    let trackIDs: [UUID]
    var transfer: PlaylistTransfer?
    let didAdd: (String) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var creating = false
    @State private var name = ""
    @State private var preview: Playlist?
    @State private var confirming = false
    @State private var duplicates: PlaylistDuplicatePolicy = .skipExisting
    @State private var saveError: String?

    private var quickAdd: Bool { transfer == nil && trackIDs.count == 1 }
    private var verb: String { transfer.map { $0.moving ? "Move" : "Copy" } ?? "Add" }

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = library.playlists.filter {
            $0.id != transfer?.source.id && (term.isEmpty || $0.name.localizedCaseInsensitiveContains(term))
        }
        NavigationStack {
            List {
                if let saveError { Text(verbatim: saveError).foregroundStyle(.red) }
                if !quickAdd {
                    Section {
                        Picker("Duplicates", selection: $duplicates) {
                            ForEach(PlaylistDuplicatePolicy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } footer: {
                        Text(
                            transfer?.moving == true
                                ? "Skipped entries stay in the source playlist."
                                : "Skip Existing adds a song only once. Add Anyway keeps every selected occurrence.")
                    }
                }
                Section {
                    Button("New Playlist…", systemImage: "plus") {
                        saveError = nil
                        name = ""
                        creating = true
                    }
                    ForEach(matches) { playlist in
                        Button {
                            if quickAdd, let track = trackIDs.first,
                                !playlist.entries.contains(where: { $0.trackID == track })
                            {
                                apply(to: playlist)
                            } else {
                                preview = playlist
                                confirming = true
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: playlist.name)
                                Text("\(playlist.entries.count) entries").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                } header: {
                    Text("\(verb) \(trackIDs.count) selected to")
                }
            }
            .searchable(text: $query, prompt: "Find a destination playlist")
            .navigationTitle("\(verb) to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .confirmationDialog(
                "Confirm Playlist Edit", isPresented: $confirming, titleVisibility: .visible, presenting: preview
            ) { destination in
                if quickAdd {
                    Button("Add Anyway") { apply(to: destination, policy: .addAnyway) }
                    Button("Skip Existing", role: .cancel) {}
                } else {
                    let count = duplicates.countToAdd(trackIDs, to: destination.entries)
                    Button("\(verb) \(count) to \(destination.name)") { apply(to: destination) }.disabled(count == 0)
                    Button("Cancel", role: .cancel) {}
                }
            } message: { destination in
                if quickAdd {
                    Text("This song is already in \(destination.name). Add another entry?")
                } else {
                    let count = duplicates.countToAdd(trackIDs, to: destination.entries)
                    Text(
                        "\(trackIDs.count) selected · \(duplicates.rawValue) · \(count) to add, \(trackIDs.count - count) to skip. Playback is unchanged."
                    )
                }
            }
            .alert("New Playlist", isPresented: $creating) {
                TextField("Playlist name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create and \(verb)") { apply(to: nil) }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("\(duplicates.countToAdd(trackIDs, to: [])) entries · \(duplicates.rawValue)")
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func apply(to existing: Playlist?, policy: PlaylistDuplicatePolicy? = nil) {
        let policy = policy ?? duplicates
        do {
            try library.changeMembership { catalog in
                let destination: UUID
                if let existing {
                    guard catalog.playlists.first(where: { $0.id == existing.id })?.entries == existing.entries else {
                        throw PlaylistEditError.changed
                    }
                    destination = existing.id
                } else {
                    destination = try catalog.createPlaylist(named: name)
                }
                if let transfer {
                    guard
                        catalog.playlists.first(where: { $0.id == transfer.source.id })?.entries
                            == transfer.source.entries
                    else {
                        throw PlaylistEditError.changed
                    }
                    try catalog.transferEntries(
                        transfer.selected, from: transfer.source.id, to: destination, moving: transfer.moving,
                        duplicates: policy)
                } else {
                    try catalog.addTracks(trackIDs, to: destination, duplicates: policy)
                }
            }
            didAdd(existing?.name ?? name.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            saveError = error.localizedDescription
        }
    }
}
