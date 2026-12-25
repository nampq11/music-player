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
        switch self {
        case .album:
            return AlbumKey.inPlaybackOrder(tracks)
        case .newest:
            return Array(tracks.reversed())
        case .title, .artist:
            return tracks.sorted { lhs, rhs in
                if self == .artist {
                    let order = lhs.artist.localizedStandardCompare(rhs.artist)
                    if order != .orderedSame { return order == .orderedAscending }
                }
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
            }
        }
    }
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
                    CollectionPlaybackControls(collection: section.rawValue) { tracksInSection }
                        .padding(.horizontal)
                        .padding(.bottom, 8)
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

    private var tracksInSection: [Track] {
        switch section {
        case .songs: order.sorted(library.tracks)
        case .albums: AlbumKey.inPlaybackOrder(library.tracks)
        case .artists: tracksInArtistOrder(library.tracks)
        }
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
                List {
                    CollectionPlaybackControls(collection: kind.title) { tracks }
                    SongRows(tracks: tracks)
                }
                .listStyle(.plain)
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
        case .album(let album): album.tracks(in: library.tracks)
        case .artist(let artist): AlbumKey.inPlaybackOrder(library.tracks.filter { $0.artist == artist })
        case .favorites: SongOrder.title.sorted(library.tracks.filter { library.favoriteIDs.contains($0.id) })
        case .recent: library.recentlyPlayed
        }
    }
}

/// The same native controls start the exact ordering supplied by each browse surface.
struct CollectionPlaybackControls: View {
    let collection: String
    let tracks: () -> [Track]
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout =
            typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Button {
                playback.playCollection(tracks(), shuffled: false)
            } label: {
                Label("Play All", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel("Play All, \(collection)")
            Button {
                playback.playCollection(tracks(), shuffled: true)
            } label: {
                Label("Shuffle All", systemImage: "shuffle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel("Shuffle All, \(collection)")
        }
        .buttonStyle(.bordered)
    }
}
