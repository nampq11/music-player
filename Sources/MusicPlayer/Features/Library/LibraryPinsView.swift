import Foundation
import PlayerCore
import SwiftUI

struct PinAction: View {
    let target: LibraryPinTarget
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let pinned = library.isPinned(target)
        Button(pinned ? "Unpin" : "Pin to Library", systemImage: pinned ? "pin.slash" : "pin") {
            library.setPinned(!pinned, target: target)
        }
    }
}

private struct PinPresentation: Identifiable {
    enum Destination {
        case song(UUID)
        case collection(CollectionKind)
        case playlist(UUID)
        case smart(SmartCollectionID)
    }

    let id: UUID
    let title: String
    let subtitle: String
    let symbol: String
    let artwork: URL?
    let destination: Destination

    @MainActor
    static func items(in library: LibraryStore) -> [Self] {
        guard !library.pins.isEmpty else { return [] }
        // One lookup per track/playlist and pin; never search the catalog again for every tile.
        let tracks = Dictionary(uniqueKeysWithValues: library.tracks.lazy.map { ($0.id, $0) })
        let playlists = Dictionary(uniqueKeysWithValues: library.playlists.lazy.map { ($0.id, $0) })
        let smartNames = Dictionary(uniqueKeysWithValues: library.smartPlaylists.map { ($0.id, $0.name) })
        return library.pins.compactMap { pin in
            switch pin.target {
            case .song(let id):
                guard let track = tracks[id] else { return nil }
                return Self(
                    id: pin.id, title: track.title, subtitle: "Song · \(track.artist)", symbol: "music.note",
                    artwork: library.artworkURL(for: track), destination: .song(id))
            case .album(let id):
                guard let track = tracks[id] else { return nil }
                let album = AlbumKey(track)
                return Self(
                    id: pin.id, title: album.name, subtitle: "Album · \(album.artist)", symbol: "music.note",
                    artwork: library.artworkURL(for: track), destination: .collection(.album(album)))
            case .artist(let id):
                guard let track = tracks[id] else { return nil }
                return Self(
                    id: pin.id, title: track.artist, subtitle: "Artist", symbol: "person",
                    artwork: nil, destination: .collection(.artist(track.artist)))
            case .playlist(let id):
                guard let playlist = playlists[id] else { return nil }
                return Self(
                    id: pin.id, title: playlist.name, subtitle: "Playlist", symbol: "music.note.list",
                    artwork: nil, destination: .playlist(id))
            case .smart(let collection):
                let title: String?
                switch collection {
                case .builtIn(let kind): title = kind.title
                case .saved(let id): title = smartNames[id]
                }
                guard let title else { return nil }
                return Self(
                    id: pin.id, title: title, subtitle: "Smart playlist", symbol: "music.note.list",
                    artwork: nil, destination: .smart(collection))
            case .favorites, .recent:
                let kind: CollectionKind = pin.target == .favorites ? .favorites : .recent
                return Self(
                    id: pin.id, title: kind.title, subtitle: "Collection", symbol: kind.symbol,
                    artwork: nil, destination: .collection(kind))
            }
        }
    }
}

struct LibraryPinsStrip: View {
    let manage: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("library.pinsExpanded") private var expanded = true
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 168
    @ScaledMetric(relativeTo: .body) private var tileHeight: CGFloat = 52

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    expanded.toggle()
                } label: {
                    Label("Pins", systemImage: expanded ? "chevron.down" : "chevron.right")
                        .font(.headline)
                        .frame(minHeight: 44)
                }
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Text(library.pins.count.formatted()).foregroundStyle(.secondary)
                Spacer()
                Button(action: manage) {
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Edit Pins")
            }
            .padding(.horizontal, 16)
            if expanded {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(PinPresentation.items(in: library)) { item in
                            tile(item)
                                .frame(width: tileWidth, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
                // A horizontal scroll view otherwise takes the remaining vertical proposal
                // and competes with the library list. Reserve a compact, text-scaled row.
                .frame(height: typeSize.isAccessibilitySize ? tileHeight * 2 : tileHeight)
                .scrollIndicators(.hidden)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func tile(_ item: PinPresentation) -> some View {
        switch item.destination {
        case .song(let id):
            Button {
                guard let track = library.tracks.first(where: { $0.id == id }) else { return }
                playback.select(track, from: [track])
            } label: {
                HStack(spacing: 6) {
                    PinLabel(item: item)
                    Image(systemName: "play.fill").font(.caption).accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Play \(item.title)")
            .accessibilityHint(item.subtitle)
        case .collection(let kind):
            NavigationLink {
                SongCollection(kind: kind)
            } label: {
                PinLabel(item: item)
            }
        case .smart(let collection):
            NavigationLink {
                SmartPlaylistDetail(id: collection)
            } label: {
                PinLabel(item: item)
            }
        case .playlist(let id):
            NavigationLink {
                PlaylistDetail(id: id)
            } label: {
                PinLabel(item: item)
            }
        }
    }
}

private struct PinLabel: View {
    let item: PinPresentation
    @Environment(\.libraryDisplay) private var display
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 8) {
            CoverArt(url: display.showsArtwork ? item.artwork : nil, placeholder: item.symbol)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.medium))
                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ManagePinsView: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let items = PinPresentation.items(in: library)
        let ids = items.map(\.id)
        let move: (IndexSet, Int) -> Void = { library.movePins(fromOffsets: $0, toOffset: $1, expected: ids) }
        List {
            if items.isEmpty {
                ContentUnavailableView(
                    "No pins yet", systemImage: "pin",
                    description: Text("Pin songs, albums, artists, or playlists from their actions menu."))
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack {
                        PinLabel(item: item)
                        Button {
                            library.removePin(item.id)
                        } label: {
                            Image(systemName: "pin.slash")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Unpin \(item.title)")
                    }
                    .buttonStyle(.plain)
                    .moveActions(index: index, count: items.count, move: move)
                }
                .onMove(perform: move)
            }
        }
        .navigationTitle("Pins")
        .toolbar {
            if items.count > 1 {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
    }
}
