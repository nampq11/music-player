import Foundation
import SwiftUI

extension View {
    /// Offer the same move as the native drag handle without requiring a drag gesture.
    func moveActions(index: Int, count: Int, move: @escaping (IndexSet, Int) -> Void) -> some View {
        accessibilityActions {
            if index > 0 {
                Button("Move earlier") { move(IndexSet(integer: index), index - 1) }
            }
            if index + 1 < count {
                Button("Move later") { move(IndexSet(integer: index), index + 2) }
            }
        }
    }
}
