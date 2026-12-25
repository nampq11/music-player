import Foundation

/// A present value means the file was inspected, even if it supplied no useful album tags.
public struct AlbumTags: Codable, Equatable, Sendable {
    public let artist: String?
    public let disc: UInt16?
    public let track: UInt16?

    public init(artist: String? = nil, disc: UInt16? = nil, track: UInt16? = nil) {
        // Bound the raw UTF-8 data before Unicode trimming and counting; one grapheme can be arbitrarily large.
        self.artist = artist.flatMap { raw in
            guard raw.utf8.prefix(4097).count <= 4096 else { return nil }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && name.count <= 1024 && name.rangeOfCharacter(from: .controlCharacters) == nil
                ? name : nil
        }
        self.disc = disc.flatMap { $0 > 0 ? $0 : nil }
        self.track = track.flatMap { $0 > 0 ? $0 : nil }
    }

    private enum CodingKeys: String, CodingKey { case artist, disc, track }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            artist: try? values.decode(String.self, forKey: .artist),
            disc: try? values.decode(UInt16.self, forKey: .disc),
            track: try? values.decode(UInt16.self, forKey: .track))
    }

    /// ID3 uses a positive index, optionally followed by the total (e.g. “03/12”).
    public static func number(from text: String) -> UInt16? {
        guard text.utf8.prefix(33).count <= 32 else { return nil }
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(
            separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let index = positiveNumber(parts[0]) else { return nil }
        if parts.count == 2 {
            guard let total = positiveNumber(parts[1]), index <= total else { return nil }
        }
        return index
    }

    private static func positiveNumber(_ text: Substring) -> UInt16? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let number = UInt16(text), number > 0 else {
            return nil
        }
        return number
    }

    /// iTunes trkn/disk atoms store two reserved bytes, a big-endian index and total, and optional padding.
    public static func number(from data: Data) -> UInt16? {
        guard data.count == 6 || data.count == 8 else { return nil }
        let bytes = [UInt8](data)
        guard bytes[0] == 0, bytes[1] == 0, bytes.dropFirst(6).allSatisfy({ $0 == 0 }) else { return nil }
        let index = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        let total = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
        return index > 0 && (total == 0 || index <= total) ? index : nil
    }
}

public struct AlbumKey: Hashable, Sendable {
    public let name: String
    public let artist: String

    public init(_ track: Track) {
        name = track.album
        artist = track.albumTags?.artist ?? track.artist
    }

    /// Keep one track per release, preferring the first available cover.
    public static func representatives(in tracks: some Sequence<Track>) -> [(key: Self, value: Track)] {
        let albums = Dictionary(tracks.lazy.map { (Self($0), $0) }) { current, next in
            current.artworkAvailable != true && next.artworkAvailable == true ? next : current
        }
        return albums.sorted { ordered($0.key, $1.key) }
    }

    public func tracks(in library: [Track]) -> [Track] {
        library.filter { Self($0) == self }.sorted(by: Self.trackOrder)
    }

    public static func inPlaybackOrder(_ tracks: [Track]) -> [Track] {
        // Compare release names once per group, not for every pair of tracks in a large library.
        Dictionary(grouping: tracks) { Self($0) }
            .sorted { ordered($0.key, $1.key) }
            .flatMap { $0.value.sorted(by: trackOrder) }
    }

    private static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.name == rhs.name ? precedes(lhs.artist, rhs.artist) : precedes(lhs.name, rhs.name)
    }

    static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        let order = lhs.localizedStandardCompare(rhs)
        return order == .orderedSame ? lhs < rhs : order == .orderedAscending
    }

    private static func trackOrder(_ lhs: Track, _ rhs: Track) -> Bool {
        let a = lhs.albumTags
        let b = rhs.albumTags
        let leftDisc = a?.disc ?? 1
        let rightDisc = b?.disc ?? 1
        if leftDisc != rightDisc { return leftDisc < rightDisc }
        // An unnumbered song follows all numbered tracks on its disc, including track 65535.
        let leftTrack = a?.track.map(Int.init) ?? Int.max
        let rightTrack = b?.track.map(Int.init) ?? Int.max
        if leftTrack != rightTrack { return leftTrack < rightTrack }
        if lhs.title != rhs.title { return precedes(lhs.title, rhs.title) }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// Artist browsing uses the performer, not the album artist on a compilation.
public func artistCounts(in tracks: some Sequence<Track>) -> [(key: String, value: Int)] {
    let counts = tracks.reduce(into: [String: Int]()) { $0[$1.artist, default: 0] += 1 }
    return counts.sorted { AlbumKey.precedes($0.key, $1.key) }
}

public func tracksInArtistOrder(_ tracks: [Track]) -> [Track] {
    let performers = Dictionary(grouping: tracks, by: \.artist)
    return performers.sorted { AlbumKey.precedes($0.key, $1.key) }.flatMap { AlbumKey.inPlaybackOrder($0.value) }
}
