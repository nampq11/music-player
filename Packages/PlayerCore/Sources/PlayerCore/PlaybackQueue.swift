import Foundation

public enum RepeatMode: String, Codable, Sendable {
    case off, all, one
}

public enum QueuePlacement: Sendable {
    case next, last
}

public struct QueueEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let track: Track
    public let isAutoplay: Bool

    init(_ track: Track, id: UUID = UUID(), isAutoplay: Bool = false) {
        self.isAutoplay = isAutoplay
        self.id = id
        self.track = track
    }
}

public struct PlaybackQueue: Sendable {
    // Stable occurrence IDs allow the same song to appear more than once.
    public private(set) var entries: [QueueEntry] = []
    public private(set) var currentIndex: Int?
    public private(set) var repeatMode: RepeatMode = .off
    public private(set) var autoplaySuspended = false
    // The order before shuffling. An empty queue is never shuffled.
    fileprivate var unshuffledOrder: [UUID]?

    public var tracks: [Track] { entries.map(\.track) }
    public var currentEntryID: UUID? { currentIndex.map { entries[$0].id } }
    public var current: Track? { currentIndex.map { entries[$0].track } }
    public var isShuffled: Bool { unshuffledOrder != nil }
    public var hasNext: Bool { currentIndex.map { $0 + 1 < entries.count || repeatMode == .all } ?? false }
    public var hasPrevious: Bool { currentIndex.map { $0 > 0 || repeatMode == .all } ?? false }

    public init() {}

    /// A collection command replaces the whole queue but never changes the repeat setting.
    /// Shuffle the first occurrence as well; the regular toggle preserves an already selected song.
    @discardableResult
    public mutating func startCollection(
        _ tracks: [Track], shuffled: Bool, policy: ShufflePolicy = .standard
    ) -> Track? {
        let eligible = shuffled ? policy.eligible(tracks) : tracks
        guard !eligible.isEmpty else { return nil }
        autoplaySuspended = false
        entries = eligible.map { QueueEntry($0) }
        unshuffledOrder = shuffled ? entries.map(\.id) : nil
        if shuffled { policy.shuffle(&entries[...]) }
        currentIndex = 0
        return current
    }

    @discardableResult
    public mutating func replace(
        with tracks: [Track], startingAt id: UUID, policy: ShufflePolicy = .standard
    ) -> Track? {
        replace(with: tracks, startingAtOffset: tracks.firstIndex { $0.id == id } ?? -1, policy: policy)
    }

    /// Resolve the exact occurrence before filtering or shuffling. Hidden siblings do not inherit an explicit tap.
    @discardableResult
    public mutating func replace(
        with tracks: [Track], startingAtOffset selected: Int, policy: ShufflePolicy = .standard
    ) -> Track? {
        let shuffle = isShuffled
        autoplaySuspended = false
        guard tracks.indices.contains(selected) else {
            entries = []
            currentIndex = nil
            unshuffledOrder = nil
            return nil
        }
        var index = 0
        entries = tracks.enumerated().compactMap { offset, track in
            guard !shuffle || offset == selected || !policy.excludedTrackIDs.contains(track.id) else { return nil }
            if offset < selected { index += 1 }
            return QueueEntry(track)
        }
        currentIndex = index
        if shuffle {
            unshuffledOrder = entries.map(\.id)
            let selected = entries.remove(at: index)
            policy.shuffle(&entries[...])
            entries.insert(selected, at: 0)
            currentIndex = 0
        }
        return current
    }

    public mutating func enqueue(_ track: Track) {
        let entry = QueueEntry(track)
        entries.append(entry)
        unshuffledOrder?.append(entry.id)
        if currentIndex == nil { currentIndex = 0 }
    }

    public mutating func enqueue(_ tracks: [Track], at placement: QueuePlacement) {
        guard !tracks.isEmpty else { return }
        guard placement == .next, let currentIndex else {
            for track in tracks { enqueue(track) }
            return
        }
        let currentID = entries[currentIndex].id
        let additions = tracks.map { QueueEntry($0) }
        entries.insert(contentsOf: additions, at: currentIndex + 1)
        // Preserve the requested successor even if shuffle is turned off before it plays.
        if let originalIndex = unshuffledOrder?.firstIndex(of: currentID) {
            unshuffledOrder?.insert(contentsOf: additions.lazy.map(\.id), at: originalIndex + 1)
        }
    }

    @discardableResult
    public mutating func selectEntry(_ id: UUID) -> Track? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        currentIndex = index
        return entries[index].track
    }

    @discardableResult
    public mutating func next() -> Track? {
        guard let index = currentIndex, hasNext else { return nil }
        currentIndex = (index + 1) % entries.count
        return current
    }

    @discardableResult
    public mutating func previous() -> Track? {
        guard let index = currentIndex, hasPrevious else { return nil }
        currentIndex = index == 0 ? entries.count - 1 : index - 1
        return current
    }

    // A user pressing Next skips the song even when Repeat One is selected.
    @discardableResult
    public mutating func advanceAfterEnd() -> Track? {
        repeatMode == .one ? current : next()
    }

    /// Start exactly one recommendation at natural exhaustion; preserve every manual occurrence and its baseline order.
    @discardableResult
    public mutating func continueWithAutoplay(_ track: Track) -> Bool {
        guard !autoplaySuspended, let index = currentIndex, index == entries.count - 1, repeatMode == .off,
            entries[index].track.id != track.id
        else { return false }
        if let index = entries.firstIndex(where: \.isAutoplay) {
            let previous = entries.remove(at: index)
            unshuffledOrder?.removeAll { $0 == previous.id }
        }
        let entry = QueueEntry(track, isAutoplay: true)
        entries.append(entry)
        unshuffledOrder?.append(entry.id)
        currentIndex = entries.count - 1
        return true
    }

    public mutating func resumeAutoplay() { autoplaySuspended = false }

    public mutating func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    public mutating func toggleShuffle(policy: ShufflePolicy = .standard) {
        if let order = unshuffledOrder {
            let selected = currentEntryID
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            entries = order.compactMap { byID[$0] }
            restoreSelection(to: selected)
            unshuffledOrder = nil
        } else if !entries.isEmpty {
            unshuffledOrder = entries.map(\.id)
            let start = currentIndex.map { $0 + 1 } ?? 0
            policy.shuffle(&entries[start...])
        }
    }

    public mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let updated = entries.moved(fromOffsets: offsets, toOffset: destination)
        guard updated != entries else { return }
        let selected = currentEntryID
        entries = updated
        restoreSelection(to: selected)
        // A deliberate reorder makes the visible sequence the new manual order.
        unshuffledOrder = nil
    }

    /// One pass through the upcoming queue, counting repeated occurrences and not repeat-mode loops.
    public var upcomingDuration: TimeInterval {
        guard let currentIndex else { return 0 }
        return entries[(currentIndex + 1)...].reduce(0) { $0 + $1.track.duration }
    }

    /// Transport and metadata may update while confirming. Never clear other occurrences than those reviewed.
    public mutating func clearKeepingCurrent(ifMatching confirmed: PlaybackQueue) -> Bool {
        guard currentEntryID == confirmed.currentEntryID,
            entries.elementsEqual(confirmed.entries, by: { $0.id == $1.id })
        else {
            return false
        }
        autoplaySuspended = !entries.isEmpty
        if entries.count > 1, let currentIndex {
            entries = [entries[currentIndex]]
            self.currentIndex = 0
            unshuffledOrder = nil
        }
        return true
    }

    public mutating func removeEntry(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let selected = currentEntryID
        entries.remove(at: index)
        unshuffledOrder?.removeAll { $0 == id }
        if entries.isEmpty {
            unshuffledOrder = nil
            autoplaySuspended = false
        }
        if selected == id {
            currentIndex = entries.isEmpty ? nil : min(index, entries.count - 1)
        } else {
            restoreSelection(to: selected)
        }
    }

    public mutating func reconcile(with tracks: [Track]) {
        let catalog = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let start = currentIndex ?? 0
        let next = entries[start...].first { catalog[$0.track.id] != nil }?.id
        entries = entries.compactMap { entry in
            catalog[entry.track.id].map { QueueEntry($0, id: entry.id, isAutoplay: entry.isAutoplay) }
        }
        let available = Set(entries.map(\.id))
        unshuffledOrder?.removeAll { !available.contains($0) }
        if entries.isEmpty {
            unshuffledOrder = nil
            autoplaySuspended = false
        }
        restoreSelection(to: next ?? entries.last?.id)
    }

    /// A structural change re-finds the selected occurrence by its identity.
    private mutating func restoreSelection(to id: UUID?) {
        currentIndex = entries.firstIndex { $0.id == id }
    }
}

// The checkpoint contains identities, never file paths or duplicated audio metadata.
public struct PlaybackBookmark: Codable, Equatable, Sendable {
    private struct Reference: Codable, Equatable, Sendable {
        let id: UUID
        let trackID: UUID
        let autoplay: Bool?
    }

    // The store refuses a snapshot that declares another version before reading the rest of it.
    static let currentVersion = 1
    private let version: Int
    // A missing generation denotes a valid checkpoint from the previous format.
    public let generation: UUID?
    private let entries: [Reference]
    private let selected: UUID?
    private let originalOrder: [UUID]?
    private let repeatMode: RepeatMode
    private let seconds: Double
    private let autoplaySuspended: Bool?

    public init(queue: PlaybackQueue, position: Double, generation: UUID = UUID()) {
        version = Self.currentVersion
        self.generation = generation
        entries = queue.entries.map { Reference(id: $0.id, trackID: $0.track.id, autoplay: $0.isAutoplay ? true : nil) }
        selected = queue.currentEntryID
        originalOrder = queue.unshuffledOrder
        repeatMode = queue.repeatMode
        autoplaySuspended = queue.autoplaySuspended ? true : nil
        seconds = position.isFinite ? max(0, position) : 0
    }

    /// Undo holds at most one session-only, identity-only bookmark. Larger edits need explicit confirmation.
    public static let undoEntryLimit = 10_000

    public init?(beforeEditing queue: PlaybackQueue, position: Double) {
        guard !queue.entries.isEmpty, queue.entries.count <= Self.undoEntryLimit else { return nil }
        self.init(queue: queue, position: position)
    }

    /// Validate only referenced files, once per catalog identity, without blocking transport or opening media.
    @concurrent
    public func recoverQueue(using tracks: [Track], in storage: LibraryStorage, excluding unavailable: Set<UUID>)
        async throws -> (queue: PlaybackQueue, position: Double, missingOccurrences: Int)
    {
        guard !entries.isEmpty, entries.count <= Self.undoEntryLimit else { throw CatalogError.invalidIndex }
        try LibraryStorage.requireDirectory(storage.root)
        try LibraryStorage.requireDirectory(storage.music)
        let wanted = Set(entries.lazy.map(\.trackID)).subtracting(unavailable)
        var readable: [Track] = []
        for track in tracks {
            try Task.checkCancellation()
            guard wanted.contains(track.id), let url = storage.readableAudioURL(for: track),
                FileManager.default.isReadableFile(atPath: url.path)
            else { continue }
            readable.append(track)
        }
        let result = try restore(using: readable)
        return (result.queue, result.position, entries.count - result.queue.entries.count)
    }

    public func restore(using tracks: [Track], progress: PlaybackProgress? = nil) throws
        -> (queue: PlaybackQueue, position: Double, requiresSnapshot: Bool)
    {
        let ids = Set(entries.map(\.id))
        guard version == Self.currentVersion else { throw CatalogError.unknownVersion }
        guard ids.count == entries.count, seconds.isFinite, seconds >= 0,
            entries.lazy.filter({ $0.autoplay == true }).prefix(2).count <= 1,
            selected.map(ids.contains) ?? entries.isEmpty,
            originalOrder.map({ !$0.isEmpty && $0.count == ids.count && Set($0) == ids }) ?? true
        else { throw CocoaError(.fileReadCorruptFile) }
        let catalog = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = entries.compactMap { ref in
            catalog[ref.trackID].map { QueueEntry($0, id: ref.id, isAutoplay: ref.autoplay == true) }
        }
        let available = Set(known.map(\.id))
        let index = entries.firstIndex { $0.id == selected } ?? 0
        let current = entries[index...].first { available.contains($0.id) }?.id ?? known.last?.id
        let queue = PlaybackQueue(
            entries: known, selected: current, mode: repeatMode,
            originalOrder: originalOrder?.filter(available.contains), autoplaySuspended: autoplaySuspended == true)
        let duration = queue.current?.duration ?? 0
        let fallback = current == selected ? min(seconds, duration) : 0
        let position: Double
        if let progress, let generation, generation == progress.generation,
            current == selected, current == progress.entryID,
            progress.seconds.isFinite, progress.seconds >= 0, progress.seconds <= duration
        {
            position = progress.seconds
        } else {
            position = fallback
        }
        return (queue, position, generation == nil || known.count != entries.count)
    }
}

/// A position-only checkpoint belongs to one successfully committed queue generation and occurrence.
public struct PlaybackProgress: Codable, Equatable, Sendable {
    public let generation: UUID
    public let entryID: UUID
    public let seconds: Double

    public init(generation: UUID, entryID: UUID, seconds: Double) {
        self.generation = generation
        self.entryID = entryID
        self.seconds = seconds
    }
}

extension PlaybackQueue {
    fileprivate init(
        entries: [QueueEntry], selected: UUID?, mode: RepeatMode, originalOrder: [UUID]?, autoplaySuspended: Bool
    ) {
        self.entries = entries
        repeatMode = mode
        self.autoplaySuspended = !entries.isEmpty && autoplaySuspended
        unshuffledOrder = entries.isEmpty ? nil : originalOrder
        restoreSelection(to: selected)
    }
}
