import Foundation
import PlayerCore
import SwiftUI

extension SongOrder {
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
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.libraryDisplay) private var display
    @State private var selectedSection: LibrarySection?
    @State private var destination: Destination?

    private enum Destination: Hashable { case customize, settings, pins, selectSongs }

    private var section: LibrarySection { selectedSection ?? display.defaultSection }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !library.tracks.isEmpty {
                browsePicker.padding(.horizontal, 18)
            }
            if display.showsPins && !library.pins.isEmpty {
                LibraryPinsStrip { destination = .pins }
            }
            if library.tracks.isEmpty {
                ContentUnavailableView {
                    Label("Your library is empty", systemImage: "music.note")
                } description: {
                    Text("Import music from Files to listen offline.")
                } actions: {
                    Button("Import Music", action: importMusic)
                        .buttonStyle(.borderedProminent)
                        .disabled(library.isImporting)
                }
            } else {
                switch section {
                case .songs:
                    List { SongRows(tracks: library.songOrder.sorted(library.tracks)) }
                        .listStyle(.plain)
                case .albums: albumBrowser
                case .artists: artistList
                }
            }
        }
        .modifier(RootNavigationTitle(title: "Library"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if section == .songs && library.tracks.count > 1 {
                        Picker("Sort songs", selection: Binding(get: { library.songOrder }, set: library.setSongOrder))
                        {
                            ForEach(SongOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Divider()
                    }
                    if !library.tracks.isEmpty {
                        Button("Play All", systemImage: "play.fill") {
                            playback.playCollection(tracksInSection, shuffled: false)
                        }
                        .accessibilityLabel("Play All, \(section.rawValue)")
                        Button("Shuffle All", systemImage: "shuffle") {
                            playback.playCollection(tracksInSection, shuffled: true)
                        }
                        .accessibilityLabel("Shuffle All, \(section.rawValue)")
                        Divider()
                        Button("Select Songs…", systemImage: "checklist") { destination = .selectSongs }
                    }
                    Button("Manage Pins", systemImage: "pin") { destination = .pins }
                    Button("Customize Library", systemImage: "slider.horizontal.3") { destination = .customize }
                    Button("Settings", systemImage: "gearshape") { destination = .settings }
                } label: {
                    Label("Library options", systemImage: "ellipsis")
                }
                Button(action: importMusic) { Label("Import music", systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
        .onAppear {
            // Changing the default affects the next Library session, not the section currently open.
            if selectedSection == nil { selectedSection = display.defaultSection }
        }
        .navigationDestination(item: $destination) { target in
            switch target {
            case .customize: LibraryDisplaySettingsView()
            case .settings: SettingsView()
            case .pins: ManagePinsView()
            case .selectSongs: SelectSongsForPlaylist(tracks: tracksInSection)
            }
        }
    }

    private var tracksInSection: [Track] {
        switch section {
        case .songs: library.songOrder.sorted(library.tracks)
        case .albums: AlbumKey.inPlaybackOrder(library.tracks)
        case .artists: tracksInArtistOrder(library.tracks)
        }
    }

    @ViewBuilder private var browsePicker: some View {
        let menu = Picker("Browse library", selection: Binding(get: { section }, set: { selectedSection = $0 })) {
            ForEach(LibrarySection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.menu)
        if typeSize.isAccessibilitySize {
            menu
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    ForEach(LibrarySection.allCases, id: \.self) { category in
                        Button {
                            selectedSection = category
                        } label: {
                            Text(category.rawValue)
                                .font(.subheadline.weight(section == category ? .semibold : .medium))
                                .foregroundStyle(
                                    section == category
                                        ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.secondary)
                                )
                                .frame(minWidth: 44, minHeight: 44)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(.tint)
                                        .frame(height: section == category ? 2 : 0)
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(section == category ? .isSelected : [])
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Browse library")
                menu
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 14)], alignment: .leading, spacing: 18) {
                    ForEach(albums, id: \.key) { album in
                        albumLink(album.key, representative: album.value, tile: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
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
    @Environment(\.libraryDisplay) private var display

    var body: some View {
        let compact = !tile && display.compactRows && !typeSize.isAccessibilitySize
        let coverSize: CGFloat = compact ? 36 : 48
        let layout =
            tile ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if display.showsArtwork || tile {
                // Grid tiles retain their dimensions and scroll identity when artwork is switched off.
                CoverArt(url: display.showsArtwork ? artwork : nil)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(width: tile ? nil : coverSize, height: tile ? nil : coverSize)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(album.name).font(typeSize.isAccessibilitySize ? .body : .subheadline.weight(.semibold))
                Text(album.artist).font(typeSize.isAccessibilitySize ? .subheadline : .caption).foregroundStyle(
                    .secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ArtistLabel: View {
    let name: String
    let songCount: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.libraryDisplay) private var display

    var body: some View {
        let compact = display.compactRows && !typeSize.isAccessibilitySize
        let size: CGFloat = compact ? 34 : 42
        HStack(spacing: 10) {
            Image(systemName: "person")
                .font(.system(size: 20))
                .foregroundStyle(.tint)
                .frame(width: size, height: size)
                .background(.tint.opacity(0.09), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(typeSize.isAccessibilitySize ? .body : .subheadline.weight(.medium))
                Text(songCountLabel(songCount)).font(typeSize.isAccessibilitySize ? .subheadline : .caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        .frame(minHeight: 44)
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

func collectionSummary(_ tracks: [Track]) -> String {
    "\(songCountLabel(tracks.count)) · \(timeString(tracks.reduce(0) { $0 + $1.duration }))"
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

/// The same native controls start the exact ordering supplied by each browse surface.
struct CollectionPlaybackControls: View {
    let collection: String
    var compact = false
    let tracks: () -> [Track]
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if compact {
            buttons.buttonStyle(.plain).foregroundStyle(.tint)
        } else {
            buttons.buttonStyle(.bordered)
        }
    }

    private var buttons: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: compact ? 24 : 8))
        return layout {
            Button {
                playback.playCollection(tracks(), shuffled: false)
            } label: {
                Label("Play All", systemImage: "play.fill")
                    .frame(maxWidth: compact ? nil : .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Play All, \(collection)")
            Button {
                playback.playCollection(tracks(), shuffled: true)
            } label: {
                Label("Shuffle All", systemImage: "shuffle")
                    .frame(maxWidth: compact ? nil : .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Shuffle All, \(collection)")
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
