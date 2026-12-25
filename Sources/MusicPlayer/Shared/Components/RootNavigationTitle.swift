import SwiftUI

/// Keep the system-owned header compact where the latest navigation bar supports an inline large title.
struct RootNavigationTitle: ViewModifier {
    let title: String
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder func body(content: Content) -> some View {
        let titled = content.navigationTitle(title).modifier(QueueUndoToolbar())
        if #available(iOS 26.0, *), !typeSize.isAccessibilitySize {
            titled.toolbarTitleDisplayMode(.inlineLarge)
        } else {
            titled.navigationBarTitleDisplayMode(.large)
        }
    }
}
