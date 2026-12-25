import Foundation
import PlayerCore
import SwiftUI

enum CollectionKind {
    case album(AlbumKey)
    case artist(String)
    case favorites, recent

    var title: String {
        switch self {
        case .album(let album): album.name
        case .artist(let name): name
        case .favorites: "Favorites"
        case .recent: "Recently Played"
        }
    }

    var symbol: String {
        switch self {
        case .album: "music.note"
        case .artist: "person"
        case .favorites: "heart"
        case .recent: "clock"
        }
    }
}

struct SongCollection: View {
    let kind: CollectionKind
    @Environment(LibraryStore.self) private var library
    @Environment(\.libraryDisplay) private var display
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var selectingSongs = false

    var body: some View {
        let tracks = tracksInCollection
        Group {
            if tracks.isEmpty {
                ContentUnavailableView("No songs yet", systemImage: "music.note.list")
            } else {
                ScopedTrackSearch(tracks: tracks) { query, scopes in
                    List {
                        overview(for: tracks)
                            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
                            .listRowSeparator(.hidden)
                        Group {
                            if query.isFiltered {
                                ScopePlaybackControls(name: kind.title, scopes: scopes)
                            } else {
                                CollectionPlaybackControls(collection: kind.title) { scopes.results }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                        if scopes.results.isEmpty { Text("No matching songs.").foregroundStyle(.secondary) }
                        SongRows(tracks: scopes.results)
                    }
                    .listStyle(.plain)
                    .toolbar {
                        if let target = pinTarget(for: tracks) {
                            ToolbarItem(placement: .topBarTrailing) {
                                collectionActions(
                                    target: target, tracks: tracks, scoped: scopes.results,
                                    filtered: query.isFiltered)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .modifier(QueueUndoToolbar())
        .navigationDestination(isPresented: $selectingSongs) { SelectSongsForPlaylist(tracks: tracks) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if tracks.isEmpty, let target = pinTarget(for: tracks) {
                ToolbarItem(placement: .topBarTrailing) {
                    collectionActions(target: target, tracks: [], scoped: [], filtered: false)
                }
            }
        }
    }

    private func collectionActions(target: LibraryPinTarget, tracks: [Track], scoped: [Track], filtered: Bool)
        -> some View
    {
        Menu {
            if case .album = kind, !scoped.isEmpty {
                QueueActions(scope: filtered ? "Results" : nil) { scoped }
            }
            if !tracks.isEmpty {
                Button("Select Songs…", systemImage: "checklist") { selectingSongs = true }
            }
            PinAction(target: target)
        } label: {
            Label("Collection actions", systemImage: "ellipsis")
        }
    }

    private func pinTarget(for tracks: [Track]) -> LibraryPinTarget? {
        switch kind {
        case .album:
            (tracks.first(where: { $0.artworkAvailable == true }) ?? tracks.first).map { .album($0.id) }
        case .artist:
            tracks.first.map { .artist($0.id) }
        case .favorites:
            .favorites
        case .recent:
            .recent
        }
    }

    private func overview(for tracks: [Track]) -> some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        let albumArtist: String? = if case .album(let album) = kind { album.artist } else { nil }
        let artwork: URL? =
            if case .album(let album) = kind, display.showsArtwork {
                // Use the same first available cover in library insertion order as the album browser.
                library.tracks.first { AlbumKey($0) == album && $0.artworkAvailable == true }
                    .flatMap { library.artworkURL(for: $0) }
            } else { nil }
        return layout {
            if display.showsArtwork {
                CoverArt(url: artwork, placeholder: kind.symbol)
                    .frame(width: 96, height: 96)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title).font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let albumArtist {
                    Text(albumArtist).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(collectionSummary(tracks)).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var tracksInCollection: [Track] {
        switch kind {
        case .album(let album): album.tracks(in: library.tracks)
        case .artist(let artist): AlbumKey.inPlaybackOrder(library.tracks.filter { $0.artist == artist })
        case .favorites: SongOrder.title.sorted(library.tracks.filter { library.favoriteIDs.contains($0.id) })
        case .recent: library.recentlyPlayed
        }
    }
}
