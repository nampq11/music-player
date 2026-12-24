import Foundation

public struct PlaybackQueue: Sendable {
    public private(set) var tracks: [Track] = []
    public private(set) var currentIndex: Int?

    public var current: Track? {
        guard let currentIndex else { return nil }
        return tracks[currentIndex]
    }

    public var hasNext: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < tracks.count
    }

    public var hasPrevious: Bool {
        guard let currentIndex else { return false }
        return currentIndex > 0
    }

    public init() {}

    @discardableResult
    public mutating func replace(with tracks: [Track], startingAt id: UUID) -> Track? {
        self.tracks = tracks
        currentIndex = tracks.firstIndex { $0.id == id }
        return current
    }

    @discardableResult
    public mutating func next() -> Track? {
        guard hasNext, let currentIndex else { return nil }
        self.currentIndex = currentIndex + 1
        return current
    }

    @discardableResult
    public mutating func previous() -> Track? {
        guard hasPrevious, let currentIndex else { return nil }
        self.currentIndex = currentIndex - 1
        return current
    }
}
