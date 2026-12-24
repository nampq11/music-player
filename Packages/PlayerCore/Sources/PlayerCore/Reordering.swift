import Foundation

extension Array {
    /// The order after dragging the rows at `offsets` to `destination`, both reported against the
    /// original indexes as SwiftUI's onMove does. Anything out of range leaves the order unchanged.
    func moved(fromOffsets offsets: IndexSet, toOffset destination: Int) -> [Element] {
        guard !offsets.isEmpty, offsets.allSatisfy(indices.contains), (0...count).contains(destination) else {
            return self
        }
        var remaining = enumerated().compactMap { offsets.contains($0.offset) ? nil : $0.element }
        // The destination still counts the rows about to leave from in front of it.
        remaining.insert(contentsOf: offsets.map { self[$0] },
                         at: destination - offsets.filter { $0 < destination }.count)
        return remaining
    }
}
