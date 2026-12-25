import Foundation

/// Counts actual playback starts. A legacy start can be counted but has no measured duration.
public struct ListeningTotal: Codable, Equatable, Sendable {
    public private(set) var plays: Int
    public private(set) var listenedSeconds: Double
    public private(set) var lastPlayed: Date?
    public private(set) var unmeasuredPlays: Int

    public init(plays: Int = 0, listenedSeconds: Double = 0, lastPlayed: Date? = nil, unmeasuredPlays: Int = 0) {
        self.plays = plays
        self.listenedSeconds = listenedSeconds
        self.lastPlayed = lastPlayed
        self.unmeasuredPlays = unmeasuredPlays
    }

    mutating func add(_ other: Self) {
        plays += other.plays
        listenedSeconds += other.listenedSeconds
        unmeasuredPlays += other.unmeasuredPlays
        if let date = other.lastPlayed, lastPlayed.map({ $0 < date }) ?? true { lastPlayed = date }
    }

    fileprivate var rank: (seconds: Double, plays: Int) { (listenedSeconds, plays) }

    var isValid: Bool {
        (0...1_000_000_000_000).contains(plays) && (0...plays).contains(unmeasuredPlays)
            && listenedSeconds.isFinite && (0...1_000_000_000_000).contains(listenedSeconds)
            && (plays == 0 ? lastPlayed == nil : lastPlayed.flatMap(ListeningPeriod.day) != nil)
    }
}

/// Whole UTC days keep exports, deletion and Recap reproducible after travel or a timezone change.
public enum ListeningPeriod: String, CaseIterable, Sendable {
    case week = "Week"
    case month = "Month"
    case year = "Year"
    case all = "All time"

    public func interval(at date: Date = Date(), previous: Bool = false) -> DateInterval? {
        let field: Calendar.Component
        switch self {
        case .week: field = .weekOfYear
        case .month: field = .month
        case .year: field = .year
        case .all: return nil
        }
        let calendar = Self.calendar
        guard let current = calendar.dateInterval(of: field, for: date) else { return nil }
        return previous ? calendar.dateInterval(of: field, for: current.start.addingTimeInterval(-1)) : current
    }

    static var calendar: Calendar {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .gmt
        return cal
    }

    static func day(_ date: Date) -> Int? {
        let number = floor(date.timeIntervalSince1970 / 86_400)
        guard number.isFinite, (-719_162...2_932_896).contains(number) else { return nil }
        return Int(number)
    }

    static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

    static func days(in interval: DateInterval?) -> Range<Int>? {
        guard let interval, let start = day(interval.start), let end = day(interval.end) else { return nil }
        return start..<end
    }
}

extension PlayEvent {
    /// The start belongs to its UTC day; elapsed audio belongs to the days on which it advanced.
    func contributions(_ consume: (Int, ListeningTotal) -> Void) {
        guard let start = ListeningPeriod.day(date) else { return }
        consume(start, ListeningTotal(plays: 1, lastPlayed: date, unmeasuredPlays: measuredDays == nil ? 1 : 0))
        for (day, seconds) in measuredDays ?? [:] { consume(day, ListeningTotal(listenedSeconds: seconds)) }
    }
}

/// Only evicted events are aggregated. No copy of a retained event also exists in this archive.
struct ListeningArchive: Codable, Equatable, Sendable {
    static let dayLimit = 400
    static let rowLimit = 4_096
    private(set) var days: [Int: [UUID: ListeningTotal]] = [:]
    private(set) var lifetime: [UUID: ListeningTotal] = [:]
    private(set) var compactedThrough: Int?

    init(
        days: [Int: [UUID: ListeningTotal]] = [:], lifetime: [UUID: ListeningTotal] = [:], compactedThrough: Int? = nil
    ) {
        self.days = days
        self.lifetime = lifetime
        self.compactedThrough = compactedThrough
    }

    mutating func collect(_ event: PlayEvent) {
        event.contributions { add($1, on: $0, trackID: event.trackID) }
        compact()
    }

    mutating func add(_ total: ListeningTotal, on day: Int, trackID: UUID) {
        if let compactedThrough, day <= compactedThrough {
            lifetime[trackID, default: ListeningTotal()].add(total)
        } else {
            days[day, default: [:]][trackID, default: ListeningTotal()].add(total)
        }
    }

    mutating func compact() {
        var rows = days.values.reduce(0) { $0 + $1.count }
        guard days.count > Self.dayLimit || rows > Self.rowLimit else { return }
        for day in days.keys.sorted() {
            guard days.count > Self.dayLimit || rows > Self.rowLimit, let old = days.removeValue(forKey: day)
            else { break }
            rows -= old.count
            for (track, total) in old { lifetime[track, default: ListeningTotal()].add(total) }
            compactedThrough = day
        }
    }

    mutating func removeTracks(_ ids: Set<UUID>) {
        for id in ids { lifetime.removeValue(forKey: id) }
        if lifetime.isEmpty { compactedThrough = nil }
        days = days.compactMapValues { totals in
            let remaining = totals.filter { !ids.contains($0.key) }
            return remaining.isEmpty ? nil : remaining
        }
    }

    mutating func removeDays(_ range: Range<Int>) {
        days = days.filter { !range.contains($0.key) }
    }

    func isValid(for ids: Set<UUID>) -> Bool {
        guard days.count <= Self.dayLimit, days.values.reduce(0, { $0 + $1.count }) <= Self.rowLimit,
            lifetime.isEmpty == (compactedThrough == nil),
            compactedThrough.map({ (-719_162...2_932_896).contains($0) }) ?? true,
            lifetime.allSatisfy({ id, total in
                ids.contains(id) && total.isValid
                    && (total.lastPlayed.flatMap(ListeningPeriod.day).map { day in
                        compactedThrough.map { day <= $0 } ?? false
                    } ?? true)
            })
        else { return false }
        return days.allSatisfy { day, totals in
            (-719_162...2_932_896).contains(day) && (compactedThrough.map { day > $0 } ?? true)
                && !totals.isEmpty
                && totals.allSatisfy { id, total in
                    ids.contains(id) && total.isValid
                        && (total.lastPlayed.map { ListeningPeriod.day($0) == day } ?? true)
                }
        }
    }
}

/// A non-nil interval always describes complete UTC days, with an exclusive end.
public struct ListeningReport: Sendable {
    public let interval: DateInterval?
    public let hasPeriodDetail: Bool
    public let tracks: [UUID: ListeningTotal]
    public let total: ListeningTotal

    init(history: [PlayEvent], archive: ListeningArchive, interval: DateInterval?) {
        self.interval = interval
        let range = ListeningPeriod.days(in: interval)
        if let range, let compactedThrough = archive.compactedThrough, compactedThrough >= range.lowerBound {
            hasPeriodDetail = false
            tracks = [:]
            total = ListeningTotal()
            return
        }
        hasPeriodDetail = true
        var totals = interval == nil ? archive.lifetime : [:]
        for (day, rows) in archive.days where range?.contains(day) ?? true {
            for (track, total) in rows { totals[track, default: ListeningTotal()].add(total) }
        }
        for event in history {
            event.contributions { day, value in
                if range?.contains(day) ?? true { totals[event.trackID, default: ListeningTotal()].add(value) }
            }
        }
        tracks = totals
        total = tracks.values.reduce(into: ListeningTotal()) { $0.add($1) }
    }

    public func rankedTracks(in library: [Track]) -> [Track] {
        library.filter { tracks[$0.id] != nil }.sorted { lhs, rhs in
            let left = tracks[lhs.id, default: ListeningTotal()]
            let right = tracks[rhs.id, default: ListeningTotal()]
            if left.rank != right.rank { return left.rank > right.rank }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// An explicit Files export is intentionally separate from a metadata backup. No paths, event log or audio.
    public func export(library: [Track]) throws -> Data {
        struct Row: Encodable {
            let title: String
            let artist: String
            let album: String
            let albumArtist: String
            let totals: ListeningTotal
        }
        struct Export: Encodable {
            let version = 1
            let calendar = "ISO 8601; UTC; Monday-start weeks; start inclusive, end exclusive"
            let rangeStart: Date?
            let rangeEnd: Date?
            let total: ListeningTotal
            let tracks: [Row]
        }
        guard hasPeriodDetail else { throw CatalogError.invalidIndex }
        let rows = rankedTracks(in: library).compactMap { track in
            tracks[track.id].map {
                Row(
                    title: track.title, artist: track.artist, album: track.album, albumArtist: AlbumKey(track).artist,
                    totals: $0)
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(
            Export(rangeStart: interval?.start, rangeEnd: interval?.end, total: total, tracks: rows))
    }
}

extension ListeningReport {
    public struct Group: Sendable {
        public let name: String
        public let subtitle: String?
        public let total: ListeningTotal
    }

    /// Album identity matches Library, including compilation album artists.
    public func groups(in library: [Track]) -> (artists: [Group], albums: [Group]) {
        var artists: [String: ListeningTotal] = [:]
        var albums: [AlbumKey: ListeningTotal] = [:]
        for track in library {
            guard let total = tracks[track.id] else { continue }
            artists[track.artist, default: ListeningTotal()].add(total)
            albums[AlbumKey(track), default: ListeningTotal()].add(total)
        }
        func ranked(_ a: Group, _ b: Group) -> Bool {
            if a.total.rank != b.total.rank { return a.total.rank > b.total.rank }
            return (a.name, a.subtitle ?? "") < (b.name, b.subtitle ?? "")
        }
        return (
            artists.map { Group(name: $0.key, subtitle: nil, total: $0.value) }.sorted(by: ranked),
            albums.map { Group(name: $0.key.name, subtitle: $0.key.artist, total: $0.value) }.sorted(by: ranked)
        )
    }
}
