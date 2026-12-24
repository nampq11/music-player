import SwiftUI

@main
struct MusicPlayerApp: App {
    @State private var library = LibraryStore()
    @State private var playback = PlaybackService()

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library, playback: playback)
        }
    }
}
