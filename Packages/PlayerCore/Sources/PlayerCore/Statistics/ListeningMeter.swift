import Foundation

/// Samples actual media advance while the transport is playing, not time since a Play request.
/// Reset continuity before seeks, changes of item, pauses, stalls, and interruptions.
public struct ListeningMeter: Sendable {
    private var previous: (position: Double, uptime: Double, date: Date)?
    public private(set) var days: [Int: Double] = [:]
    private var dirty = false
    private enum Participation: Sendable {
        case awaitingStart, excluded
        case recording(UUID)
    }
    private var participation = Participation.awaitingStart
    public var eventID: UUID? {
        if case .recording(let id) = participation { return id }
        return nil
    }

    public init() {}

    /// AVPlayer may send several playing notifications around a seek or resume: only the first one counts.
    @discardableResult
    public mutating func begin(record: (UUID) -> Bool) -> Bool {
        guard case .awaitingStart = participation else { return false }
        let id = UUID()
        let accepted = record(id)
        participation = accepted ? .recording(id) : .excluded
        return accepted
    }

    public mutating func excludeCurrentPlay() {
        guard case .recording = participation else { return }
        self = Self()
        participation = .excluded
    }

    public mutating func breakContinuity() { previous = nil }

    public mutating func sample(position: Double, uptime: Double, date: Date) {
        guard eventID != nil else { return }
        guard position.isFinite, position >= 0, uptime.isFinite, ListeningPeriod.day(date) != nil else {
            breakContinuity()
            return
        }
        defer { previous = (position, uptime, date) }
        guard let previous else { return }
        let wall = date.timeIntervalSince(previous.date)
        let elapsed = uptime - previous.uptime
        let advance = position - previous.position
        // Never infer a jump, a changed device clock, or unobserved hours as listening.
        guard advance > 0, elapsed > 0, elapsed <= 3_600, wall > 0,
            abs(wall - elapsed) < 1, abs(advance - elapsed) <= min(0.25, elapsed * 0.1)
        else { return }
        let seconds = min(advance, elapsed, wall)
        let start = date.addingTimeInterval(-seconds)
        guard let first = ListeningPeriod.day(start), let last = ListeningPeriod.day(date) else { return }
        if first == last {
            days[first, default: 0] += seconds
        } else {
            let afterMidnight = date.timeIntervalSince(ListeningPeriod.date(last))
            days[first, default: 0] += max(0, seconds - afterMidnight)
            if afterMidnight > 0 { days[last, default: 0] += afterMidnight }
        }
        dirty = true
    }

    /// Cumulative snapshots make checkpoint retries idempotent.
    public mutating func takeChangedDays() -> [Int: Double]? {
        guard dirty else { return nil }
        dirty = false
        return days
    }
}
