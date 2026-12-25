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
