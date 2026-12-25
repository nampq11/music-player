import SwiftUI

/// Only the most recent reversible edit adds a control, in the same navigation context as the action.
struct QueueUndoToolbar: ViewModifier {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    func body(content: Content) -> some View {
        content.toolbar {
            if let id = playback.undoID {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Undo Queue Edit", systemImage: "arrow.uturn.backward") {
                        playback.undoQueueEdit(id, using: library)
                    }
                    .disabled(playback.isRecoveringQueue)
                    .accessibilityHint("Restores the previous queue and playhead, paused.")
                }
            }
        }
    }
}
