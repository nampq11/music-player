import PlayerCore
import SwiftUI

struct MembershipSelectionRow: View {
    let title: String
    let detail: String
    let id: UUID
    @Binding var selection: Set<UUID>
    var textSpacing: CGFloat?

    var body: some View {
        let isSelected = selection.contains(id)
        Button {
            if selection.remove(id) == nil { selection.insert(id) }
        } label: {
            HStack {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: textSpacing) {
                    Text(verbatim: title)
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PlaylistBulkControls: View {
    let playlist: Playlist
    let visible: [PlaylistEntry]
    let manualOrder: Bool
    @Binding var selected: Set<UUID>
    @Environment(LibraryStore.self) private var library
    @State private var transfer: TransferRequest?
    @State private var removing: Set<UUID> = []
    @State private var confirmingRemoval = false
    @State private var repositioning: MoveRequest?

    private struct TransferRequest: Identifiable {
        let id = UUID()
        let value: PlaylistTransfer
        let trackIDs: [UUID]
    }

    private struct MoveRequest: Identifiable {
        let id = UUID()
        let playlist: Playlist
        let selection: Set<UUID>
    }

    var body: some View {
        let ids = Set(visible.map(\.id))
        let active = selected.intersection(ids)
        Section {
            Button(
                active.count == ids.count && !ids.isEmpty ? "Deselect All Results" : "Select All \(ids.count) Results"
            ) {
                if active == ids {
                    selected.subtract(ids)
                } else {
                    selected.formUnion(ids)
                }
            }
            .disabled(ids.isEmpty)
            Menu("Edit \(active.count) Selected", systemImage: "checklist") {
                Button("Copy to Playlist…", systemImage: "plus.square.on.square") {
                    prepareTransfer(active, moving: false)
                }
                Button("Move to Playlist…", systemImage: "arrow.right.square") { prepareTransfer(active, moving: true) }
                if manualOrder {
                    Button("Change Position…", systemImage: "arrow.up.arrow.down") {
                        repositioning = MoveRequest(playlist: playlist, selection: active)
                    }
                }
                Button("Remove Entries…", systemImage: "minus.circle", role: .destructive) {
                    removing = active
                    confirmingRemoval = true
                }
            }
            .disabled(active.isEmpty)
            if library.playlistUndo?.includes(playlist.id) == true {
                Button("Undo Membership Edit", systemImage: "arrow.uturn.backward", action: library.undoMembership)
            }
        } footer: {
            Text(
                manualOrder
                    ? "Only selected entries in these results are edited. Selections outside these results are retained."
                    : "Only selected entries in these results are edited. Selections outside these results are retained. Clear the search and use collection order to reorder."
            )
        }
        .sheet(item: $transfer) { request in
            PlaylistDestinationPicker(trackIDs: request.trackIDs, transfer: request.value) { _ in
                selected.subtract(request.value.selected)
                transfer = nil
            }
        }
        .sheet(item: $repositioning) { request in
            PlaylistPositionPicker(playlist: request.playlist, selected: request.selection) {
                selected.subtract(request.selection)
                repositioning = nil
            }
        }
        .confirmationDialog(
            "Remove \(removing.count) entries from \(playlist.name)?", isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove \(removing.count) Entries", role: .destructive) {
                library.removeEntries(removing, from: playlist.id)
                if let current = library.playlists.first(where: { $0.id == playlist.id }) {
                    selected.formIntersection(current.entries.map(\.id))
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the selected occurrences are removed. Your files and active queue stay unchanged.")
        }
    }

    private func prepareTransfer(_ active: Set<UUID>, moving: Bool) {
        let request = PlaylistTransfer(source: playlist, selected: active, moving: moving)
        transfer = TransferRequest(
            value: request, trackIDs: playlist.entries.compactMap { active.contains($0.id) ? $0.trackID : nil })
    }
}

private struct PlaylistPositionPicker: View {
    let playlist: Playlist
    let selected: Set<UUID>
    let didMove: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        let titles = Dictionary(uniqueKeysWithValues: library.tracks.map { ($0.id, $0.title) })
        NavigationStack {
            List {
                if let failure { Text(verbatim: failure).foregroundStyle(.red) }
                Section {
                    Button("Move to End") { move(before: nil) }
                } footer: {
                    Text("Move \(selected.count) entries in \(playlist.name), keeping their relative order.")
                }
                Section("Move before entry") {
                    ForEach(Array(playlist.entries.enumerated()), id: \.element.id) { offset, entry in
                        if !selected.contains(entry.id), let title = titles[entry.trackID] {
                            Button("\(offset + 1). \(title)") { move(before: entry.id) }
                        }
                    }
                }
            }
            .navigationTitle("Change Position")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func move(before anchor: UUID?) {
        do {
            try library.changeMembership { catalog in
                guard catalog.playlists.first(where: { $0.id == playlist.id })?.entries == playlist.entries else {
                    throw PlaylistEditError.changed
                }
                try catalog.reorderEntries(selected, in: playlist.id, before: anchor)
            }
            didMove()
        } catch { failure = error.localizedDescription }
    }
}

struct CombinePlaylistsView: View {
    let folderID: UUID?
    var original: Playlist?
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var name = ""
    @State private var query = ""
    @State private var duplicates: PlaylistDuplicatePolicy = .addAnyway
    @State private var errorMessage: String?

    var body: some View {
        let sources = original.map { [$0] } ?? library.playlists.filter { selected.contains($0.id) }
        let trackIDs = sources.flatMap(\.trackIDs)
        let count = duplicates.countToAdd(trackIDs, to: [])
        let matches = library.playlists.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        NavigationStack {
            Form {
                if let errorMessage { Text(verbatim: errorMessage).foregroundStyle(.red) }
                Section("New playlist") {
                    TextField("Name", text: $name)
                    if original == nil {
                        Picker("Duplicates", selection: $duplicates) {
                            ForEach(PlaylistDuplicatePolicy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                }
                if original == nil {
                    Section("Source playlists") {
                        TextField("Find a playlist", text: $query)
                        ForEach(matches) { list in
                            MembershipSelectionRow(
                                title: list.name, detail: "\(list.entries.count) entries",
                                id: list.id, selection: $selected)
                        }
                    }
                }
                Section {
                    Text("\(count) entries · \(duplicates.rawValue)")
                    Text(sources.map(\.name).joined(separator: " → ")).foregroundStyle(.secondary)
                } header: {
                    Text("Preview")
                } footer: {
                    Text("Source playlists, audio and the active queue stay unchanged.")
                }
            }
            .navigationTitle(original == nil ? "Merge Playlists" : "Duplicate Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save(sources) }
                        .disabled(
                            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || (original == nil && sources.count < 2))
                }
            }
            .onAppear {
                if let original, name.isEmpty { name = String(original.name.prefix(95)) + " Copy" }
            }
        }
    }

    private func save(_ sources: [Playlist]) {
        do {
            try library.changeMembership { catalog in
                let actual = Dictionary(uniqueKeysWithValues: catalog.playlists.map { ($0.id, $0.entries) })
                guard sources.allSatisfy({ actual[$0.id] == $0.entries }) else { throw PlaylistEditError.changed }
                try catalog.combinePlaylists(sources.map(\.id), named: name, in: folderID, duplicates: duplicates)
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
