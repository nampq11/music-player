import Foundation
import PlayerCore
import SwiftUI

struct PlaylistsView: View {
    var folderID: UUID? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.libraryDisplay) private var display
    @State private var merging = false
    @State private var creating = false
    @State private var creatingFolder = false
    @State private var importingPlaylist = false
    @State private var name = ""

    private var compact: Bool { display.usesCompactRows(at: typeSize) }
    private var coverSize: CGFloat { compact ? 36 : 44 }
    private var rowPadding: CGFloat { compact ? 2 : 5 }

    var body: some View {
        let folder = folderID.flatMap { id in library.folders.first { $0.id == id } }
        let folderIsAvailable = folderID == nil || folder != nil
        Group {
            if folderIsAvailable {
                browser
            } else {
                ContentUnavailableView("Folder unavailable", systemImage: "folder")
            }
        }
        .buttonStyle(.plain)
        .modifier(RootNavigationTitle(title: folder?.name ?? "Playlists"))
        .toolbar {
            if folderIsAvailable {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New Playlist…", systemImage: "music.note.list") { beginCreating() }
                        Button("New Folder…", systemImage: "folder.badge.plus") { beginCreating(folder: true) }
                        Button("Import Playlist…", systemImage: "square.and.arrow.down") { importingPlaylist = true }
                        if library.playlists.count > 1 {
                            Button("Merge Playlists…", systemImage: "rectangle.stack.badge.plus") { merging = true }
                        }
                    } label: {
                        Label("Create playlist or folder", systemImage: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $merging) { CombinePlaylistsView(folderID: folderID) }
        .sheet(isPresented: $importingPlaylist) { PlaylistImportView(folderID: folderID) }
        .alert(creatingFolder ? "New Folder" : "New Playlist", isPresented: $creating) {
            TextField(creatingFolder ? "Folder name" : "Playlist name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                if creatingFolder {
                    library.createFolder(named: name, in: folderID)
                } else {
                    library.createPlaylist(named: name, in: folderID)
                }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var browser: some View {
        let visible = library.playlists.filter { $0.folderID == folderID }
        let children = library.folders.filter { $0.parentID == folderID }
        let pinned = folderID == nil && display.showsPins ? pinnedPlaylists : []
        let artwork = display.showsArtwork ? playlistArtwork(in: visible + pinned) : [:]
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if folderID == nil {
                    sectionHeading("Collections")
                    savedCollections.padding(.bottom, 16)
                    if !pinned.isEmpty {
                        sectionHeading("Pinned")
                        playlistRows(pinned, artwork: artwork)
                        Spacer().frame(height: 16)
                    }
                    Text("All Playlists")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                    if library.playlists.contains(where: { !$0.entries.isEmpty }) {
                        CollectionPlaybackControls(collection: "Your playlists", compact: true) {
                            library.songs(in: library.playlists)
                        }
                        .padding(.bottom, 8)
                    }
                }
                PlaylistFolderRows(parentID: folderID, folders: children)
                playlistRows(visible, artwork: artwork)
                if children.isEmpty && visible.isEmpty {
                    Button {
                        beginCreating()
                    } label: {
                        Label(folderID == nil ? "Create your first playlist" : "Create a playlist", systemImage: "plus")
                            .frame(minHeight: 44)
                    }
                }
                if folderID == nil {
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
            }
            .padding()
        }
    }

    private func sectionHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 6)
    }

    private var pinnedPlaylists: [Playlist] {
        let ids = library.pins.compactMap { pin -> UUID? in
            guard case .playlist(let id) = pin.target else { return nil }
            return id
        }
        guard !ids.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: library.playlists.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    private var savedCollections: some View {
        VStack(spacing: 0) {
            collectionRow(.favorites, count: library.favoriteIDs.count)
            Divider().accessibilityHidden(true)
            collectionRow(.recent, count: Set(library.history.lazy.map(\.trackID)).count)
            Divider().accessibilityHidden(true)
            NavigationLink {
                SmartPlaylistsView()
            } label: {
                Label("Smart Playlists", systemImage: "music.note.list")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
    }

    private func collectionRow(_ kind: CollectionKind, count: Int) -> some View {
        NavigationLink {
            SongCollection(kind: kind)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: coverSize, height: coverSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title).font(typeSize.isAccessibilitySize ? .body : .subheadline.weight(.medium))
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

    private func playlistRows(_ playlists: [Playlist], artwork: [UUID: Track]) -> some View {
        ForEach(playlists) { playlist in
            HStack(spacing: 4) {
                NavigationLink {
                    PlaylistDetail(id: playlist.id)
                } label: {
                    HStack(spacing: 12) {
                        if display.showsArtwork {
                            let cover = playlist.entries.lazy.compactMap { artwork[$0.trackID] }.first
                            CoverArt(url: cover.flatMap { library.artworkURL(for: $0) }, placeholder: "music.note.list")
                                .frame(width: coverSize, height: coverSize)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name).font(
                                typeSize.isAccessibilitySize ? .body : .subheadline.weight(.medium))
                            Text(songCountLabel(playlist.entries.count)).font(.caption).foregroundStyle(.secondary)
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

    private func playlistArtwork(in playlists: [Playlist]) -> [UUID: Track] {
        let wanted = Set(playlists.lazy.flatMap(\.trackIDs))
        guard !wanted.isEmpty else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: library.tracks.lazy.filter { $0.artworkAvailable == true && wanted.contains($0.id) }
                .map { ($0.id, $0) })
    }

    private func beginCreating(folder: Bool = false) {
        creatingFolder = folder
        name = ""
        creating = true
    }
}

struct PlaylistDetail: View {
    let id: UUID
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryDisplay) private var display
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let playlist = library.playlists.first(where: { $0.id == id }) {
            let songs = library.songs(in: [playlist])
            let counts = Dictionary(playlist.trackIDs.map { ($0, 1) }, uniquingKeysWith: +)
            ScopedTrackSearch(tracks: songs) { query, scopes in
                let editableOrder = !query.isFiltered && (query.sort == .relevance || query.sort == .collection)
                let visible = editableOrder ? playlist.entries : playlist.projectedEntries(for: scopes.results)
                List {
                    if selecting {
                        PlaylistBulkControls(
                            playlist: playlist, visible: visible, manualOrder: editableOrder, selected: $selected)
                    } else if !songs.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            let layout =
                                typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                : AnyLayout(HStackLayout(spacing: 12))
                            layout {
                                if display.showsArtwork {
                                    let cover = songs.first { $0.artworkAvailable == true }
                                    CoverArt(
                                        url: cover.flatMap { library.artworkURL(for: $0) },
                                        placeholder: "music.note.list"
                                    ).frame(width: 88, height: 88)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name).font(.title2.weight(.semibold))
                                        .accessibilityAddTraits(.isHeader)
                                    Text(collectionSummary(songs)).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            if query.isFiltered {
                                ScopePlaybackControls(name: playlist.name, scopes: scopes)
                            } else {
                                CollectionPlaybackControls(collection: playlist.name) { scopes.results }
                            }
                        }
                        .listRowSeparator(.hidden)
                    }
                    if !selecting {
                        NavigationLink {
                            PlaylistMembership(id: id)
                        } label: {
                            Label("Manage songs", systemImage: "plus.circle")
                        }
                    }
                    if scopes.results.isEmpty {
                        Text(songs.isEmpty ? "No songs in this playlist." : "No matching songs.").foregroundStyle(
                            .secondary)
                    } else if selecting {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                            MembershipSelectionRow(
                                title: scopes.results[index].title,
                                detail: "\(scopes.results[index].artist) · Entry \(index + 1)",
                                id: entry.id, selection: $selected)
                        }
                    } else if editableOrder {
                        let move: (IndexSet, Int) -> Void = {
                            library.moveTracks(in: id, fromOffsets: $0, toOffset: $1, expected: playlist.entries)
                        }
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                            entryRow(
                                entry, index: index, tracks: scopes.results,
                                duplicate: counts[entry.trackID, default: 0] > 1
                            )
                            .moveActions(index: index, count: visible.count, move: move)
                        }.onMove(perform: move)
                    } else {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                            entryRow(
                                entry, index: index, tracks: scopes.results,
                                duplicate: counts[entry.trackID, default: 0] > 1)
                        }
                    }
                }
                .listStyle(.plain)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if selecting {
                            Button("Done") {
                                selecting = false
                                selected = []
                            }
                        } else {
                            if editableOrder && songs.count > 1 { EditButton() }
                            PlaylistActions(
                                playlist: playlist, queueTracks: scopes.results,
                                queueScope: query.isFiltered ? "Results" : nil,
                                selectEntries: {
                                    selecting = true
                                    selected = []
                                }
                            ) { dismiss() }
                        }
                    }
                }
            }
            .navigationTitle(playlist.name)
            .modifier(QueueUndoToolbar())
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Playlist unavailable", systemImage: "music.note.list")
        }
    }
    private func entryRow(_ entry: PlaylistEntry, index: Int, tracks: [Track], duplicate: Bool) -> some View {
        SongRow(
            track: tracks[index],
            subtitle: duplicate ? "\(tracks[index].artist) · Entry \(index + 1)" : nil,
            removeFromPlaylist: { library.removeEntries([entry.id], from: id) },
            play: { playback.select(at: index, from: tracks) })
    }
}

private struct PlaylistActions: View {
    let playlist: Playlist
    var queueTracks: [Track]? = nil
    var queueScope: String? = nil
    var selectEntries: (() -> Void)?
    var didDelete: () -> Void = {}
    @State private var duplicating = false
    @State private var exporting = false
    @Environment(LibraryStore.self) private var library
    @State private var moving = false
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        Menu {
            if !(queueTracks?.isEmpty ?? playlist.entries.isEmpty) {
                QueueActions(scope: queueScope) { queueTracks ?? library.songs(in: [playlist]) }
                Divider()
            }
            if let selectEntries, !playlist.entries.isEmpty {
                Button("Select Entries…", systemImage: "checklist", action: selectEntries)
            }
            if library.playlistUndo?.includes(playlist.id) == true {
                Button("Undo Membership Edit", systemImage: "arrow.uturn.backward", action: library.undoMembership)
            }
            Button("Duplicate Playlist…", systemImage: "plus.square.on.square") { duplicating = true }
            if !playlist.entries.isEmpty {
                Button("Export Playlist…", systemImage: "square.and.arrow.up") { exporting = true }
            }
            PinAction(target: .playlist(playlist.id))
            if !library.folders.isEmpty { Button("Move to Folder…", systemImage: "folder") { moving = true } }
            Button("Rename Playlist…", systemImage: "pencil") {
                name = playlist.name
                renaming = true
            }
            Button("Delete Playlist…", systemImage: "trash", role: .destructive) { deleting = true }
        } label: {
            RowActionsLabel()
        }
        .accessibilityLabel("Actions for \(playlist.name)")
        .sheet(isPresented: $duplicating) { CombinePlaylistsView(folderID: playlist.folderID, original: playlist) }
        .sheet(isPresented: $exporting) { PlaylistExportView(playlist: playlist) }
        .sheet(isPresented: $moving) {
            FolderMovePicker(currentParent: playlist.folderID) { library.movePlaylist(playlist.id, toFolder: $0) }
        }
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
    @State private var removeID: UUID?
    @State private var confirmingRemoval = false
    @Environment(LibraryStore.self) private var library
    @Environment(\.libraryDisplay) private var display
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Group {
            if let playlist = library.playlists.first(where: { $0.id == id }) {
                if library.tracks.isEmpty {
                    ContentUnavailableView(
                        "No music yet", systemImage: "music.note",
                        description: Text("Import music from the Library tab first."))
                } else {
                    ScopedTrackSearch(tracks: library.tracks, membership: true) { _, scopes in
                        let members = Dictionary(grouping: playlist.entries, by: \.trackID)
                        if scopes.results.isEmpty {
                            ContentUnavailableView("No matching songs", systemImage: "magnifyingglass")
                        } else {
                            List(scopes.results) { track in membershipRow(track, entries: members[track.id] ?? []) }
                                .listStyle(.plain)
                        }
                    }
                }
            } else {
                ContentUnavailableView("Playlist unavailable", systemImage: "music.note.list")
            }
        }
        .navigationTitle("Manage songs")
        .confirmationDialog("Remove one playlist entry?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove Last Occurrence", role: .destructive) {
                if let removeID { library.removeEntries([removeID], from: id) }
            }
        } message: {
            Text(
                "Other occurrences and the audio file are kept. To choose a different occurrence, use Select Entries in the playlist."
            )
        }
    }

    private func membershipRow(_ track: Track, entries: [PlaylistEntry]) -> some View {
        let included = !entries.isEmpty
        return Button {
            if let last = entries.last {
                removeID = last.id
                confirmingRemoval = true
            } else {
                do { try library.changeMembership { try $0.addTrack(track.id, to: id) } } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(track.title)
                    Text(track.artist)
                        .font(display.usesCompactRows(at: typeSize) ? .caption : .subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if entries.count > 1 { Text("×\(entries.count)").font(.subheadline) }
                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(included ? Color.accentColor : Color.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(included ? "\(entries.count) entries" : "Not included")
        .accessibilityHint(included ? "Removes from playlist" : "Adds to playlist")
    }
}
