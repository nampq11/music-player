import SwiftUI

struct RowActionsLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .foregroundStyle(.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
