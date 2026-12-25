import Foundation

public enum BuiltInSmartPlaylist: String, Codable, CaseIterable, Sendable {
    case recentlyAdded, onRepeat, forgottenFavorites, neverPlayed, lossless, rediscover

    public var title: String {
        switch self {
        case .recentlyAdded: "Recently Added"
        case .onRepeat: "On Repeat"
        case .forgottenFavorites: "Forgotten Favorites"
        case .neverPlayed: "Never Played"
        case .lossless: "Lossless Collection"
        case .rediscover: "Rediscover"
        }
    }

    public var explanation: String {
        switch self {
        case .recentlyAdded:
            "Imported within the last 30 days, newest first. Earlier imports without a known date are not included."
        case .onRepeat: "Songs with two or more recorded starts and a start in the last 30 days, most played first."
        case .forgottenFavorites: "Favorites last recorded at least 30 days ago, oldest first."
        case .neverPlayed:
            "Songs with no recorded play in the available local history. Private listening and cleared history are not counted."
        case .lossless:
            "Songs with a reported FLAC, Apple Lossless or linear PCM codec. The file extension alone does not qualify."
        case .rediscover: "Previously played songs not recorded in the last 90 days, oldest first."
        }
    }
}

public enum SmartCollectionID: Hashable, Codable, Sendable {
    case builtIn(BuiltInSmartPlaylist)
    case saved(UUID)
}

public enum RuleMatch: String, Codable, Sendable { case all, any }

/// A closed, versioned vocabulary: values are data, never executable predicates.
public enum SmartRule: Equatable, Sendable, Codable {
    case artist(String)
    case genre(String)
    case year(Int)
    case codec(String)
    case favorite(Bool)
    case minimumPlays(Int)
    case daysSincePlay(Int)

    private var metadata: TrackFilter? {
        switch self {
        case .artist(let value): .artist(value)
        case .genre(let value): .genre(value)
        case .year(let value): .year(value)
        case .codec(let value): .codec(value)
        case .favorite(let value): .favorite(value)
        case .minimumPlays, .daysSincePlay: nil
        }
    }

    var isValid: Bool {
        switch self {
        case .minimumPlays(let count): return count >= 0 && count <= 1_000_000
        case .daysSincePlay(let days): return (1...36_500).contains(days)
        default: return metadata?.isValid == true
        }
    }

    fileprivate func matches(_ track: Track, in library: ListeningLibrary, now: Date) -> Bool {
        switch self {
        case .minimumPlays(let count): return (library.totals[track.id]?.plays ?? 0) >= count
        case .daysSincePlay(let days):
            return library.totals[track.id]?.lastPlayed.map { now.timeIntervalSince($0) >= Double(days) * 86_400 }
                == true
        default: return metadata?.matches(track, favoriteIDs: library.favoriteIDs) == true
        }
    }

    // A rule encodes as [field, typed operand]. Unknown fields, wrong types, missing or extra operands fail closed.
    private enum Field: String, Codable { case artist, genre, year, codec, favorite, minimumPlays, daysSincePlay }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        switch try values.decode(Field.self) {
        case .artist: self = .artist(try values.decode(String.self))
        case .genre: self = .genre(try values.decode(String.self))
        case .year: self = .year(try values.decode(Int.self))
        case .codec: self = .codec(try values.decode(String.self))
        case .favorite: self = .favorite(try values.decode(Bool.self))
        case .minimumPlays: self = .minimumPlays(try values.decode(Int.self))
        case .daysSincePlay: self = .daysSincePlay(try values.decode(Int.self))
        }
        guard values.isAtEnd && isValid else { throw CatalogError.invalidIndex }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        func pair<T: Encodable>(_ field: Field, _ value: T) throws {
            try values.encode(field)
            try values.encode(value)
        }
        switch self {
        case .artist(let v): try pair(.artist, v)
        case .genre(let v): try pair(.genre, v)
        case .year(let v): try pair(.year, v)
        case .codec(let v): try pair(.codec, v)
        case .favorite(let v): try pair(.favorite, v)
        case .minimumPlays(let v): try pair(.minimumPlays, v)
        case .daysSincePlay(let v): try pair(.daysSincePlay, v)
        }
    }
}

public struct SmartPlaylist: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let match: RuleMatch
    public let rules: [SmartRule]
    public static let maximumRules = 16
    private let version: Int

    public init(id: UUID = UUID(), name: String, match: RuleMatch, rules: [SmartRule]) throws {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.match = match
        self.rules = rules
        self.version = 1
        guard LibraryCatalog.isValidName(self.name) else { throw CatalogError.invalidName }
        guard (1...Self.maximumRules).contains(rules.count), rules.allSatisfy(\.isValid) else {
            throw CatalogError.invalidIndex
        }
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case version, id, name, match, rules }
    private struct FieldName: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .version) == 1 else { throw CatalogError.unknownVersion }
        let fields = try decoder.container(keyedBy: FieldName.self).allKeys
        let name = try values.decode(String.self, forKey: .name)
        guard Set(fields.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)),
            LibraryCatalog.isValidName(name)
        else { throw CatalogError.invalidIndex }
        var list = try values.nestedUnkeyedContainer(forKey: .rules)
        var rules: [SmartRule] = []
        while !list.isAtEnd {
            guard rules.count < Self.maximumRules else { throw CatalogError.invalidIndex }
            rules.append(try list.decode(SmartRule.self))
        }
        try self.init(
            id: values.decode(UUID.self, forKey: .id), name: name,
            match: values.decode(RuleMatch.self, forKey: .match), rules: rules)
    }
}

/// Immutable view of catalog membership and recorded local activity. Missing activity is not listening evidence.
public struct ListeningLibrary: Equatable, Sendable {
    public let tracks: [Track]
    public let favoriteIDs: Set<UUID>
    public let totals: [UUID: ListeningTotal]

    public init(tracks: [Track], favoriteIDs: Set<UUID>, totals: [UUID: ListeningTotal]) {
        self.tracks = tracks
        self.favoriteIDs = favoriteIDs
        self.totals = totals
    }

    public func songs(for playlist: SmartPlaylist, now: Date = Date()) throws -> [Track] {
        let selected = try matching { track in
            switch playlist.match {
            case .all: playlist.rules.allSatisfy { $0.matches(track, in: self, now: now) }
            case .any: playlist.rules.contains { $0.matches(track, in: self, now: now) }
            }
        }
        return try TrackQuery(sort: .title).results(in: selected)
    }

    public func songs(for kind: BuiltInSmartPlaylist, now: Date = Date()) throws -> [Track] {
        let selected = try matching { track in
            let total = totals[track.id]
            switch kind {
            case .recentlyAdded:
                return track.addedAt.map { (0...30 * 86_400).contains(now.timeIntervalSince($0)) } == true
            case .onRepeat:
                return (total?.plays ?? 0) >= 2
                    && total?.lastPlayed.map { (0...30 * 86_400).contains(now.timeIntervalSince($0)) } == true
            case .forgottenFavorites:
                return favoriteIDs.contains(track.id)
                    && total?.lastPlayed.map { now.timeIntervalSince($0) >= 30 * 86_400 } == true
            case .neverPlayed: return (total?.plays ?? 0) == 0
            case .lossless:
                switch track.codec?.lowercased() {
                case "flac", "apple lossless (alac)", "alac", "linear pcm", "lpcm", "pcm": return true
                default: return false
                }
            case .rediscover: return total?.lastPlayed.map { now.timeIntervalSince($0) >= 90 * 86_400 } == true
            }
        }
        switch kind {
        case .recentlyAdded: return try TrackQuery(sort: .newest).results(in: selected)
        case .neverPlayed, .lossless: return try TrackQuery(sort: .title).results(in: selected)
        case .onRepeat, .forgottenFavorites, .rediscover:
            var comparisons = 0
            return try selected.sorted { a, b in
                comparisons += 1
                if comparisons.isMultiple(of: 128) { try Task.checkCancellation() }
                if kind == .onRepeat {
                    let left = totals[a.id]?.plays ?? 0
                    let right = totals[b.id]?.plays ?? 0
                    if left != right { return left > right }
                } else if let left = totals[a.id]?.lastPlayed, let right = totals[b.id]?.lastPlayed, left != right {
                    return left < right
                }
                if a.title != b.title { return AlbumKey.precedes(a.title, b.title) }
                return a.id.uuidString < b.id.uuidString
            }
        }
    }

    private func matching(_ predicate: (Track) -> Bool) throws -> [Track] {
        var result: [Track] = []
        for (index, track) in tracks.enumerated() {
            if index.isMultiple(of: 64) { try Task.checkCancellation() }
            if predicate(track) { result.append(track) }
        }
        return result
    }
}

extension LibraryCatalog {
    /// Compute recorded totals on the worker evaluating a smart collection or Autoplay, not the UI actor.
    public var listeningLibrary: ListeningLibrary {
        ListeningLibrary(tracks: tracks, favoriteIDs: favoriteIDs, totals: listeningTotals)
    }
}
