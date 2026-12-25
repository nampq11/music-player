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

struct AlbumKey: Hashable, Sendable {
    let name: String
    let artist: String

    init(_ track: Track) {
        name = track.album
        artist = track.artist
    }

    /// Keep one track per release, preferring its first available cover without copying every album's songs.
    static func representatives(in tracks: some Sequence<Track>) -> [(key: Self, value: Track)] {
        let albums = Dictionary(tracks.lazy.map { (Self($0), $0) }) { current, next in
            current.artworkAvailable != true && next.artworkAvailable == true ? next : current
        }
        return albums.sorted { ordered($0.key, $1.key) }
    }

    static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        let byName = lhs.name.localizedStandardCompare(rhs.name)
        return byName == .orderedSame
            ? lhs.artist.localizedStandardCompare(rhs.artist) == .orderedAscending
            : byName == .orderedAscending
    }
}

/// Each artist with its number of tracks, in display order.
func artistCounts(in tracks: some Sequence<Track>) -> [(key: String, value: Int)] {
    let counts = tracks.reduce(into: [String: Int]()) { $0[$1.artist, default: 0] += 1 }
    return counts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
}

struct LibraryBrowser: View {
    let importMusic: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var section = LibrarySection.songs
    @State private var showingSettings = false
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
                VStack(alignment: .leading, spacing: 0) {
                    browsePicker
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    switch section {
                    case .songs:
                        List {
                            Section(order == .newest ? "Recently added" : "By \(order.rawValue.lowercased())") {
                                SongRows(tracks: order.sorted(library.tracks))
                            }
                            .textCase(nil)
                        }
                        .listStyle(.plain)
                    case .albums: albumBrowser
                    case .artists: artistList
                    }
                }
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if section == .songs && library.tracks.count > 1 {
                        Picker("Sort songs", selection: $order) {
                            ForEach(SongOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Divider()
                    }
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                } label: {
                    Label("Library options", systemImage: "ellipsis")
                }
                Button(action: importMusic) { Label("Import music", systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
        .navigationDestination(isPresented: $showingSettings) { SettingsView() }
    }

    @ViewBuilder private var browsePicker: some View {
        let picker = Picker("Browse library", selection: $section) {
            ForEach(LibrarySection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var albumBrowser: some View {
        let albums = AlbumKey.representatives(in: library.tracks)
        if typeSize.isAccessibilitySize {
            List(albums, id: \.key) { album in
                albumLink(album.key, representative: album.value, tile: false)
            }
            .listStyle(.plain)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 16)], alignment: .leading, spacing: 20) {
                    ForEach(albums, id: \.key) { album in
                        albumLink(album.key, representative: album.value, tile: true)
                    }
                }
                .padding()
            }
        }
    }

    private func albumLink(_ album: AlbumKey, representative: Track, tile: Bool) -> some View {
        NavigationLink {
            SongCollection(kind: .album(album))
        } label: {
            AlbumLabel(album: album, artwork: library.artworkURL(for: representative), tile: tile)
        }
        .buttonStyle(.plain)
    }

    private var artistList: some View {
        List(artistCounts(in: library.tracks), id: \.key) { artist in
            artistLink(artist.key, songCount: artist.value)
        }
        .listStyle(.plain)
    }
}

struct AlbumLabel: View {
    let album: AlbumKey
    let artwork: URL?
    var tile = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout =
            tile ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            CoverArt(url: artwork)
                .aspectRatio(1, contentMode: .fit)
                .frame(width: tile ? nil : 54, height: tile ? nil : 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(album.name).font(.headline)
                Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ArtistLabel: View {
    let name: String
    let songCount: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(.tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(songCountLabel(songCount)).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .accessibilityElement(children: .combine)
    }
}

func artistLink(_ name: String, songCount: Int) -> some View {
    NavigationLink {
        SongCollection(kind: .artist(name))
    } label: {
        ArtistLabel(name: name, songCount: songCount)
    }
}

func songCountLabel(_ count: Int) -> String {
    count == 1 ? "1 song" : "\(count.formatted()) songs"
}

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
}

struct SongCollection: View {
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
        .toolbar {
            if case .album = kind, !tracks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        QueueActions { tracks }
                    } label: {
                        Label("Album actions", systemImage: "ellipsis")
                    }
                }
            }
        }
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
