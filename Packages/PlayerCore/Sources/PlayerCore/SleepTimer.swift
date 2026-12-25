import Foundation

/// A sleep timer is local to this running player; neither a deadline nor an occurrence is restored at launch.
public enum SleepTimer: Equatable, Sendable {
    case off
    case countdown(until: ContinuousClock.Instant)
    case endOfTrack(entryID: UUID)

    public static let minuteRange = 1...1440

    public init?(minutes: Int, now: ContinuousClock.Instant = .now) {
        guard Self.minuteRange.contains(minutes) else { return nil }
        self = .countdown(until: now.advanced(by: .seconds(minutes * 60)))
    }

    public func shouldPause(at now: ContinuousClock.Instant = .now, ending entryID: UUID? = nil) -> Bool {
        switch self {
        case .off: false
        case .countdown(let deadline): now >= deadline
        case .endOfTrack(let selectedID): selectedID == entryID
        }
    }

    /// A manual skip or a failed item must not transfer its end timer to another copy of the same song.
    public func keepingPlayableEntry(_ entryID: UUID?) -> Self {
        if case .endOfTrack(let selectedID) = self, selectedID != entryID { return .off }
        return self
    }
}
