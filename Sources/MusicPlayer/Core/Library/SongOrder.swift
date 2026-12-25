import Foundation
import PlayerCore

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
