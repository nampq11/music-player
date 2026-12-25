import PlayerCore
import SwiftUI

@main
struct MusicPlayerApp: App {
    @State private var library = LibraryStore()
    @State private var playback = PlaybackService()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library, playback: playback)
                .onAppear {
                    guard let directory = library.checkpointDirectory else { return }
                    playback.attach(
                        tracks: library.tracks, checkpointDirectory: directory,
                        resolveURL: { library.fileURL(for: $0) }, artworkURL: { library.artworkURL(for: $0) },
                        shufflePolicy: { mode in
                            ShufflePolicy(
                                mode: mode, recentTrackIDs: library.history.lazy.map(\.trackID),
                                hiddenTrackIDs: library.hiddenTrackIDs)
                        },
                        onFirstPlay: { library.recordPlay($0, eventID: $1) },
                        onListeningProgress: { library.checkpointListening($0) },
                        autoplayCatalog: { library.collectionSnapshot })
                }
                .onChange(of: library.tracks) { _, tracks in playback.reconcile(with: tracks) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        playback.stopForExpiredSleepTimer()
                    } else {
                        playback.checkpointListening()
                        playback.saveState()
                    }
                }
        }
    }
}
