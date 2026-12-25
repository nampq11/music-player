import Foundation

public enum TrackFilter: Codable, Equatable, Sendable {
    case artist(String)
    case album(String)
    case genre(String)
    case codec(String)
    case format(String)
    case year(Int)
    case favorite(Bool)
    case duration(min: Double?, max: Double?)
    case addedSince(Date)

    public var isValid: Bool {
        switch self {
        case .artist(let text), .album(let text), .genre(let text), .codec(let text), .format(let text):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && text.utf8.prefix(4097).count <= 4096 && text.rangeOfCharacter(from: .controlCharacters) == nil
        case .year(let year): return (1000...9999).contains(year)
        case .duration(let low, let high):
            return (low != nil || high != nil) && [low, high].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
                && (low ?? 0) <= (high ?? .infinity)
        case .addedSince(let date): return date.timeIntervalSinceReferenceDate.isFinite
        case .favorite: return true
        }
    }

    public func matches(_ track: Track, favoriteIDs: Set<UUID>) -> Bool {
        isValid && accepts(track, favorites: favoriteIDs)
    }

    fileprivate func accepts(_ track: Track, favorites favoriteIDs: Set<UUID>) -> Bool {
        func equals(_ actual: String?, _ requested: String) -> Bool {
            guard let actual, actual.utf8.prefix(4097).count <= 4096 else { return false }
            return SearchText.fold(actual) == SearchText.fold(requested.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        switch self {
        case .artist(let name): return equals(track.artist, name) || equals(track.albumTags?.artist, name)
        case .album(let name): return equals(track.album, name)
        case .genre(let name): return equals(track.genre, name)
        case .codec(let name): return equals(track.codec, name)
        case .format(let name): return equals(track.format, name)
        case .year(let year): return track.releaseYear == year
        case .favorite(let value): return favoriteIDs.contains(track.id) == value
        case .duration(let low, let high): return (low ?? 0) <= track.duration && track.duration <= (high ?? .infinity)
        case .addedSince(let date): return track.addedAt.map { $0 >= date } == true
        }
    }
}

public enum TrackQuerySort: String, Codable, CaseIterable, Sendable {
    case relevance = "Best match"
    case collection = "Collection order"
    case title = "Title"
    case artist = "Artist"
    case album = "Album"
    case genre = "Genre"
    case year = "Release year"
    case newest = "Newest added"
    case duration = "Duration"
    case favorites = "Favorites first"
    case codec = "Codec"
    case format = "Format"
}

/// Text queries rank exact, prefix, substring, and then a single typo in a bounded whole word.
/// Filters are ANDed. Apart from an explicit sort, an empty query keeps the original order.
public struct TrackQuery: Equatable, Sendable {
    public var text: String
    public var filters: [TrackFilter]
    public var sort: TrackQuerySort

    public init(text: String = "", filters: [TrackFilter] = [], sort: TrackQuerySort = .relevance) {
        self.text = text
        self.filters = filters
        self.sort = sort
    }

    public static let maximumSearchBytes = 512
    public var textIsTooLong: Bool { text.utf8.prefix(Self.maximumSearchBytes + 1).count > Self.maximumSearchBytes }
    public var isFiltered: Bool {
        textIsTooLong || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !filters.isEmpty
    }

    /// Grouped search links use the same normalization and typo limits as the song list.
    public func matchesLabel(_ label: String) -> Bool {
        guard !textIsTooLong else { return false }
        let pattern = SearchText(text)
        return pattern.isEmpty || pattern.rank(label) != .max
    }

    /// The UI plays one of these immutable lists only after an explicit action.
    public func playbackScopes(in tracks: [Track], favoriteIDs: Set<UUID> = []) throws -> TrackSearchScopes {
        let visible = try results(in: tracks, favoriteIDs: favoriteIDs)
        let full: [Track]
        if !isFiltered {
            full = visible
        } else if sort == .relevance || sort == .collection {
            full = tracks
        } else {
            full = try TrackQuery(sort: sort).results(in: tracks, favoriteIDs: favoriteIDs)
        }
        return TrackSearchScopes(results: visible, fullCollection: full)
    }

    public func results(in tracks: [Track], favoriteIDs: Set<UUID> = []) throws -> [Track] {
        try Task.checkCancellation()
        guard !textIsTooLong, filters.allSatisfy(\.isValid) else { return [] }
        let pattern = SearchText(text)
        if pattern.isEmpty && filters.isEmpty && (sort == .relevance || sort == .collection) { return tracks }
        var hits: [(track: Track, rank: Int, offset: Int)] = []
        var shared: [String: Int] = [:]
        for (offset, track) in tracks.enumerated() {
            if offset.isMultiple(of: 32) { try Task.checkCancellation() }
            guard filters.allSatisfy({ $0.accepts(track, favorites: favoriteIDs) }) else { continue }
            var rank = 0
            if !pattern.isEmpty {
                rank = pattern.rank(track.title)
                // Albums and artists recur throughout large libraries. Cache ranks only during this search.
                for field in [track.artist, track.album, track.albumTags?.artist].compactMap({ $0 }) where rank != 0 {
                    let matched: Int
                    if let cached = shared[field] {
                        matched = cached
                    } else {
                        matched = pattern.rank(field)
                        shared[field] = matched
                    }
                    rank = min(rank, matched)
                }
                if rank == Int.max { continue }
            }
            hits.append((track, rank, offset))
        }
        if sort != .collection && !(sort == .relevance && pattern.isEmpty) {
            var comparisons = 0
            try hits.sort { lhs, rhs in
                comparisons += 1
                if comparisons.isMultiple(of: 128) { try Task.checkCancellation() }
                if sort == .relevance && lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                let order = sort.compare(lhs.track, rhs.track, favorites: favoriteIDs)
                if order != .orderedSame { return order == .orderedAscending }
                if lhs.track.id != rhs.track.id { return lhs.track.id.uuidString < rhs.track.id.uuidString }
                return lhs.offset < rhs.offset
            }
        }
        try Task.checkCancellation()
        return hits.map(\.track)
    }
}

/// Explicit search submissions for the current app session only. Not Codable or persisted.
public struct RecentTrackSearches: Sendable, Equatable {
    public private(set) var terms: [String] = []

    public init() {}

    public mutating func submit(_ text: String, privateListening: Bool) {
        guard !privateListening, !TrackQuery(text: text).textIsTooLong else { return }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        terms.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        terms.insert(value, at: 0)
        if terms.count > 8 { terms.removeLast() }
    }

    public mutating func clear() { terms.removeAll() }
}

public struct TrackSearchScopes: Sendable {
    public let results: [Track]
    public let fullCollection: [Track]

    public init(results: [Track], fullCollection: [Track]) {
        self.results = results
        self.fullCollection = fullCollection
    }
}

extension TrackQuerySort {
    fileprivate func compare(_ lhs: Track, _ rhs: Track, favorites: Set<UUID>) -> ComparisonResult {
        func order<T: Comparable>(_ a: T?, _ b: T?, descending: Bool = false) -> ComparisonResult {
            guard let a else { return b == nil ? .orderedSame : .orderedDescending }
            guard let b else { return .orderedAscending }
            if a == b { return .orderedSame }
            return (a < b) != descending ? .orderedAscending : .orderedDescending
        }
        func name(_ a: String?, _ b: String?) -> ComparisonResult {
            guard let a, let b else { return order(a, b) }
            return a.localizedStandardCompare(b)
        }
        let primary: ComparisonResult
        switch self {
        case .collection: return .orderedSame
        case .relevance, .title: primary = .orderedSame
        case .artist: primary = name(lhs.artist, rhs.artist)
        case .album:
            let left = AlbumKey(lhs)
            let right = AlbumKey(rhs)
            if left != right { return AlbumKey.ordered(left, right) ? .orderedAscending : .orderedDescending }
            guard lhs.id != rhs.id else { return .orderedSame }
            return AlbumKey.trackOrder(lhs, rhs) ? .orderedAscending : .orderedDescending
        case .genre: primary = name(lhs.genre, rhs.genre)
        case .year: primary = order(lhs.releaseYear, rhs.releaseYear)
        case .newest: primary = order(lhs.addedAt, rhs.addedAt, descending: true)
        case .duration: primary = order(lhs.duration, rhs.duration)
        case .favorites: primary = order(favorites.contains(lhs.id) ? 0 : 1, favorites.contains(rhs.id) ? 0 : 1)
        case .codec: primary = name(lhs.codec, rhs.codec)
        case .format: primary = name(lhs.format, rhs.format)
        }
        return primary == .orderedSame ? name(lhs.title, rhs.title) : primary
    }
}

struct SearchText {
    private let needle: String
    private let fuzzy: [Unicode.Scalar]
    var isEmpty: Bool { needle.isEmpty }

    init(_ text: String) {
        needle = Self.fold(text.trimmingCharacters(in: .whitespacesAndNewlines))
        // No fuzzy scan for short terms, phrases, long inputs, or punctuation. Exact matches remain available.
        let scalars = Array(needle.unicodeScalars.prefix(33))
        fuzzy =
            (4...32).contains(scalars.count) && scalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
            ? scalars : []
    }

    static func fold(_ value: String) -> String {
        if value.utf8.allSatisfy({ $0 < 128 }) { return value.lowercased() }
        return value.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).replacingOccurrences(of: "đ", with: "d")
    }

    func rank(_ value: String) -> Int {
        guard value.utf8.prefix(8193).count <= 8192 else { return .max }
        let folded = Self.fold(value)
        if folded == needle { return 0 }
        if folded.hasPrefix(needle) { return 1 }
        if folded.contains(needle) { return 2 }
        guard !fuzzy.isEmpty else { return .max }
        for word in folded.split(maxSplits: 48, whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(48) {
            let candidate = Array(word.unicodeScalars.prefix(34))
            if abs(candidate.count - fuzzy.count) <= 1 && oneEdit(candidate) { return 3 }
        }
        return .max
    }

    /// One insertion, deletion, substitution, or adjacent transposition. No distance matrix per song.
    private func oneEdit(_ other: [Unicode.Scalar]) -> Bool {
        var i = 0
        while i < min(fuzzy.count, other.count) && fuzzy[i] == other[i] { i += 1 }
        if i == min(fuzzy.count, other.count) { return true }
        if fuzzy.count != other.count {
            return fuzzy.dropFirst(i + (fuzzy.count > other.count ? 1 : 0))
                .elementsEqual(other.dropFirst(i + (other.count > fuzzy.count ? 1 : 0)))
        }
        if fuzzy.dropFirst(i + 1).elementsEqual(other.dropFirst(i + 1)) { return true }
        return i + 1 < fuzzy.count && fuzzy[i] == other[i + 1] && fuzzy[i + 1] == other[i]
            && fuzzy.dropFirst(i + 2).elementsEqual(other.dropFirst(i + 2))
    }
}
