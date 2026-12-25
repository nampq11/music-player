import Foundation

extension ListeningLibrary {
    /// Keep at most three ranked candidates. Only those files are checked, on the app's existing local-file boundary.
    public func autoplayCandidates(after seed: Track, excluding excluded: Set<UUID>) throws -> [Track] {
        struct Candidate {
            let track: Track
            let affinity: Int
            let lastPlay: Date?

            func precedes(_ other: Self) -> Bool {
                if affinity != other.affinity { return affinity > other.affinity }
                if lastPlay != other.lastPlay {
                    guard let lastPlay else { return true }
                    guard let date = other.lastPlay else { return false }
                    return lastPlay < date
                }
                return track.id.uuidString < other.track.id.uuidString
            }
        }

        let artist =
            seed.artist.isEmpty || seed.artist.caseInsensitiveCompare("Unknown artist") == .orderedSame
            ? nil : TrackFilter.artist(seed.artist)
        let genre = seed.genre.map(TrackFilter.genre)
        var shortlist: [Candidate] = []
        for (index, track) in tracks.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            guard track.id != seed.id, !excluded.contains(track.id) else { continue }
            let affinity =
                (artist?.matches(track, favoriteIDs: favoriteIDs) == true ? 4 : 0)
                + (genre?.matches(track, favoriteIDs: favoriteIDs) == true ? 2 : 0)
                + (favoriteIDs.contains(track.id) ? 1 : 0)
            let candidate = Candidate(track: track, affinity: affinity, lastPlay: totals[track.id]?.lastPlayed)
            let at = shortlist.firstIndex { candidate.precedes($0) } ?? shortlist.endIndex
            guard at < 3 else { continue }
            shortlist.insert(candidate, at: at)
            if shortlist.count > 3 { shortlist.removeLast() }
        }
        return shortlist.map(\.track)
    }
}
