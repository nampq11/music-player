import SwiftUI

struct PrivateListeningToggle: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        Toggle(
            "Private Listening",
            isOn: Binding(
                get: { library.privateListening },
                set: { enabled in
                    if enabled { playback.endListeningParticipation() }
                    library.setPrivateListening(enabled)
                }
            )
        )
        .accessibilityHint("Pauses listening history and Recap. Stays on until you turn it off.")
    }
}
