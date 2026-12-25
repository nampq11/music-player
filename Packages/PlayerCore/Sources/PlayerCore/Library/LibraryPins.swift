import Foundation

/// Albums and artists retain an owned track identity rather than a mutable display name.
public enum LibraryPinTarget: Codable, Hashable, Sendable {
    case song(UUID)
    case album(UUID)
    case artist(UUID)
    case playlist(UUID)
    case favorites
    case recent
    case smart(SmartCollectionID)
}

public struct LibraryPin: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var target: LibraryPinTarget
}

// Resolve anchor IDs to the same grouping keys used by the library browser.
enum PinIdentity: Hashable {
    case song(UUID)
    case album(AlbumKey)
    case artist(String)
    case playlist(UUID)
    case favorites
    case recent
    case smart(SmartCollectionID)
}

struct PinIndex {
    let tracks: [UUID: Track]
    let playlists: Set<UUID>

    let smartPlaylists: Set<UUID>

    init(tracks: [Track], playlists: [Playlist], smartPlaylists: [SmartPlaylist]) {
        self.smartPlaylists = Set(smartPlaylists.map(\.id))
        self.tracks = Dictionary(uniqueKeysWithValues: tracks.lazy.map { ($0.id, $0) })
        self.playlists = Set(playlists.map(\.id))
    }

    func identity(_ target: LibraryPinTarget) -> PinIdentity? {
        switch target {
        case .song(let id):
            tracks[id] == nil ? nil : .song(id)
        case .album(let id):
            tracks[id].map { .album(AlbumKey($0)) }
        case .artist(let id):
            tracks[id].map { .artist($0.artist) }
        case .playlist(let id):
            playlists.contains(id) ? .playlist(id) : nil
        case .smart(let collection):
            switch collection {
            case .builtIn: .smart(collection)
            case .saved(let id): smartPlaylists.contains(id) ? .smart(collection) : nil
            }
        case .favorites:
            .favorites
        case .recent:
            .recent
        }
    }
}
