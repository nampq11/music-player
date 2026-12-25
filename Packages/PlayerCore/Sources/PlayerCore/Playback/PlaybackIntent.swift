/// The player's requested transport state, independent of the actual audio session.
public enum PlaybackIntent: Equatable, Sendable {
    case paused
    case requested
    case interrupted

    public var isRequested: Bool { self == .requested }

    public mutating func requestPlay() {
        // A new explicit Play request supersedes a missing or delayed interruption end.
        self = .requested
    }

    public mutating func pause() {
        self = .paused
    }

    public mutating func interruptionBegan() {
        if self == .requested { self = .interrupted }
    }

    /// Returns whether the system recommendation permits resuming a still-pending interruption.
    @discardableResult
    public mutating func interruptionEnded(shouldResume: Bool) -> Bool {
        guard self == .interrupted else { return false }
        self = shouldResume ? .requested : .paused
        return shouldResume
    }
}
