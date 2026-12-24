import Foundation
import PlayerCore
import SwiftUI

private enum LibrarySection: String, CaseIterable {
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
}

enum SongOrder: String, CaseIterable {
    case title = "Title"
    case artist = "Artist"
    case album = "Album"
    case newest = "Recently added"

    func sorted(_ tracks: [Track]) -> [Track] {
        if self == .newest { return Array(tracks.reversed()) }
        return tracks.sorted { a, b in
            let lhs: String
            let rhs: String
            switch self {
            case .title, .newest:
                lhs = a.title
                rhs = b.title
            case .artist:
                lhs = a.artist
                rhs = b.artist
            case .album:
                lhs = a.album
                rhs = b.album
            }
            let order = lhs.localizedStandardCompare(rhs)
            return order == .orderedSame
                ? a.title.localizedStandardCompare(b.title) == .orderedAscending
                : order == .orderedAscending
        }
    }
}

private struct AlbumKey: Hashable {
    let name: String
    let artist: String

    init(_ track: Track) {
        name = track.album
        artist = track.artist
    }
}

struct LibraryBrowser: View {
    let importMusic: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var section = LibrarySection.songs
    @AppStorage("librarySongOrder") private var order = SongOrder.title

    var body: some View {
        Group {
            if library.tracks.isEmpty {
                ContentUnavailableView {
                    Label("Your library is empty", systemImage: "music.note")
                } description: {
                    Text("Import music from Files to listen offline.")
                } actions: {
                    Button("Import music", action: importMusic)
                        .buttonStyle(.borderedProminent)
                        .disabled(library.isImporting)
                }
            } else {
                List {
                    if typeSize.isAccessibilitySize {
                        browsePicker.pickerStyle(.menu)
                    } else {
                        browsePicker.pickerStyle(.segmented)
                            .listRowSeparator(.hidden)
                    }
                    switch section {
                    case .songs: SongRows(tracks: order.sorted(library.tracks))
                    case .albums: albumLinks
                    case .artists: artistLinks
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    SettingsView()
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if section == .songs && library.tracks.count > 1 {
                    Menu {
                        Picker("Sort songs", selection: $order) {
                            ForEach(SongOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label("Sort songs", systemImage: "arrow.up.arrow.down")
                    }
                }
                Button(action: importMusic) { Label("Import music", systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
    }

    private var browsePicker: some View {
        Picker("Browse library", selection: $section) {
            ForEach(LibrarySection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var albumLinks: some View {
        let groups = Dictionary(grouping: library.tracks, by: AlbumKey.init)
        let keys = groups.keys.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame
                ? $0.artist.localizedStandardCompare($1.artist) == .orderedAscending
                : order == .orderedAscending
        }
        return ForEach(keys, id: \.self) { album in
            NavigationLink {
                SongCollection(kind: .album(album))
            } label: {
                HStack(spacing: 12) {
                    CoverArt(url: groups[album]?.first.flatMap { library.artworkURL(for: $0) })
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(album.name)
                        Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var artistLinks: some View {
        let artists = Set(library.tracks.map(\.artist)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        return ForEach(artists, id: \.self) { artist in
            NavigationLink {
                SongCollection(kind: .artist(artist))
            } label: {
                Label(artist, systemImage: "person.fill")
            }
        }
    }
}

private enum CollectionKind {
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
}

private struct SongCollection: View {
    let kind: CollectionKind
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let tracks = tracksInCollection
        Group {
            if tracks.isEmpty {
                ContentUnavailableView("No songs yet", systemImage: "music.note.list")
            } else {
                List { SongRows(tracks: tracks) }.listStyle(.plain)
            }
        }
        .navigationTitle(kind.title)
    }

    private var tracksInCollection: [Track] {
        switch kind {
        case .album(let album): SongOrder.title.sorted(library.tracks.filter { AlbumKey($0) == album })
        case .artist(let artist): SongOrder.album.sorted(library.tracks.filter { $0.artist == artist })
        case .favorites: SongOrder.title.sorted(library.tracks.filter { library.favoriteIDs.contains($0.id) })
        case .recent: library.recentlyPlayed
        }
    }
}

struct SavedCollections: View {
    var body: some View {
        Section {
            NavigationLink {
                SongCollection(kind: .favorites)
            } label: {
                Label("Favorites", systemImage: "heart")
            }
            NavigationLink {
                SongCollection(kind: .recent)
            } label: {
                Label("Recently Played", systemImage: "clock")
            }
            NavigationLink {
                HistoryView()
            } label: {
                Label("Playback History", systemImage: "list.bullet")
            }
        }
    }
}
