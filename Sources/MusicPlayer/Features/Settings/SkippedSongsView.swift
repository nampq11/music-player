import PlayerCore
import SwiftUI

struct SkippedSongsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        let songs = library.songOrder.sorted(library.tracks.filter { library.hiddenTrackIDs.contains($0.id) })
        Group {
            if songs.isEmpty {
                ContentUnavailableView(
                    "No skipped songs", systemImage: "eye",
                    description: Text("Use a song’s actions to skip it in automatic play."))
            } else {
                List {
                    Section {
                        ForEach(songs) { track in
                            SongRow(track: track) { playback.select(track, from: [track]) }
                        }
                    } footer: {
                        Text(
                            "You can still play these songs yourself. Choose Allow in Shuffle & Autoplay from a song’s actions to restore it."
                        )
                    }
                }
            }
        }
        .navigationTitle("Skipped Songs")
        .modifier(QueueUndoToolbar())
    }
}
