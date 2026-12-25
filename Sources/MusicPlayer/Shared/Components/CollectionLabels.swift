import Foundation
import PlayerCore
import SwiftUI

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
