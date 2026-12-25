import Foundation
import PlayerCore
import SwiftUI

struct HistoryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @State private var selected: PlayEvent?

    var body: some View {
        let byID = Dictionary(uniqueKeysWithValues: library.tracks.map { ($0.id, $0) })
        List {
            Section {
                PrivateListeningToggle()
                NavigationLink("Listening Overview & Recap") { ListeningOverviewView() }
            } footer: {
                Text("Keep up to 500 individual starts. Older recorded listening is summarized in Recap.")
            }
            if library.history.isEmpty {
                Text("No retained playback starts.").foregroundStyle(.secondary)
            } else {
                Section("Recorded starts") {
                    ForEach(library.history) { event in
                        if let track = byID[event.trackID] {
                            HStack {
                                SongRow(
                                    track: track, subtitle: event.date.formatted(date: .abbreviated, time: .shortened)
                                ) {
                                    playback.select(track, from: [track])
                                }
                                Button(role: .destructive) {
                                    selected = event
                                } label: {
                                    Image(systemName: "minus.circle").frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove this play of \(track.title) from history")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Playback History")
        .modifier(QueueUndoToolbar())
        .confirmationDialog(
            "Remove this recorded play?",
            isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
            titleVisibility: .visible, presenting: selected
        ) { event in
            Button("Remove This Play", role: .destructive) {
                playback.endListeningParticipation(for: event.id)
                library.removeHistoryEvent(event.id)
            }
        } message: { event in
            Text(
                "Removes the start on \(event.date.formatted()) and its measured listening time. Totals and recents update; audio and queue are unchanged."
            )
        }
    }
}
