import Foundation
import PlayerCore
import SwiftUI
import UIKit

struct PlayerErrorAlert: ViewModifier {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    var enabled = true

    func body(content: Content) -> some View {
        let message = library.errorMessage ?? playback.errorMessage
        content.alert(
            "Music Player",
            isPresented: Binding(
                get: { enabled && message != nil },
                set: { presented in
                    if !presented && enabled {
                        if library.errorMessage != nil {
                            library.errorMessage = nil
                        } else {
                            playback.errorMessage = nil
                        }
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .onChange(of: playback.undoID) { _, id in
            if enabled, id != nil, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(
                    notification: .announcement, argument: "Queue changed. Undo Queue Edit is available.")
            }
        }
        .confirmationDialog(
            "Make this queue change without Undo?",
            isPresented: Binding(
                get: { enabled && playback.largeQueueEdit != nil },
                set: { if !$0 && enabled { playback.dismissLargeQueueEdit() } }
            ),
            titleVisibility: .visible, presenting: playback.largeQueueEdit
        ) { edit in
            Button("Continue Without Undo", role: .destructive) {
                playback.confirmLargeQueueEdit(edit, using: library)
            }
            Button("Cancel", role: .cancel) { playback.cancelLargeQueueEdit() }
        } message: { _ in
            Text(
                "This queue exceeds the \(PlaybackBookmark.undoEntryLimit.formatted())-entry Undo limit. Cancel to keep it unchanged."
            )
        }
    }
}
