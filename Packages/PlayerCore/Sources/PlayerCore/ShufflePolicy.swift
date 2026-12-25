import Foundation

public enum ShuffleMode: String, Sendable {
    case standard, fresh

    private static let preferenceKey = "shuffleMode"

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .standard
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }
}

/// A snapshot for one user-requested shuffle, not a second history or a live queue filter.
public struct ShufflePolicy: Sendable {
    public static let standard = ShufflePolicy(mode: .standard)
    public static let historyWindow = 20

    private let recentIDs: Set<UUID>
    // Includes explicit hide preferences and app-owned files already found unavailable.
    public var excludedTrackIDs: Set<UUID>

    public init(mode: ShuffleMode, recentTrackIDs: some Sequence<UUID> = [UUID](), hiddenTrackIDs: Set<UUID> = []) {
        recentIDs = mode == .fresh ? Set(recentTrackIDs.prefix(Self.historyWindow)) : []
        excludedTrackIDs = hiddenTrackIDs
    }

    /// Explicit selection overrides a hide for that occurrence, not other copies of the same song.
    func eligible(_ tracks: [Track], selecting id: UUID? = nil) -> [Track] {
        guard !excludedTrackIDs.isEmpty else { return tracks }
        var explicit = id
        return tracks.filter { track in
            if track.id == explicit {
                explicit = nil
                return true
            }
            return !excludedTrackIDs.contains(track.id)
        }
    }

    func shuffle(_ entries: inout ArraySlice<QueueEntry>) {
        var random = SystemRandomNumberGenerator()
        shuffle(&entries, using: &random)
    }

    func shuffle(_ entries: inout ArraySlice<QueueEntry>, using random: inout some RandomNumberGenerator) {
        entries.shuffle(using: &random)
        guard !recentIDs.isEmpty, entries.count > 1 else { return }

        // The shuffled order also randomizes each bucket. Draw without replacement: each
        // unheard-in-window occurrence has three tickets; each recent occurrence still has one.
        var fresh: [QueueEntry] = []
        var recent: [QueueEntry] = []
        for entry in entries {
            if recentIDs.contains(entry.track.id) {
                recent.append(entry)
            } else {
                fresh.append(entry)
            }
        }
        guard !fresh.isEmpty, !recent.isEmpty else { return }
        for index in entries.indices {
            let freshWeight = 3 * fresh.count
            let useFresh =
                recent.isEmpty
                || (!fresh.isEmpty && Int.random(in: 0..<(freshWeight + recent.count), using: &random) < freshWeight)
            entries[index] = useFresh ? fresh.removeLast() : recent.removeLast()
        }
    }
}
