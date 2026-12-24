import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let library: LibraryStore
    let playback: PlaybackService

    @State private var importing = false
    @State private var showingPlayer = false

    var body: some View {
        TabView {
            tab("Library", icon: "music.note.house") {
                LibraryBrowser { importing = true }
            }
            tab("Playlists", icon: "music.note.list") {
                PlaylistsView()
            }
            tab("Search", icon: "magnifyingglass") {
                SearchView()
            }
        }
        .fileImporter(
            isPresented: $importing, allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            Task { @MainActor in
                switch result {
                case .success(let urls):
                    await library.importFiles(urls)
                case .failure(let error):
                    let failure = error as NSError
                    if failure.domain == NSCocoaErrorDomain && failure.code == CocoaError.userCancelled.rawValue {
                        return
                    }
                    library.errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showingPlayer) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
                .modifier(PlayerErrorAlert())
        }
        .modifier(PlayerErrorAlert(enabled: !showingPlayer))
        .environment(library)
        .environment(playback)
    }

    private func tab<Content: View>(
        _ title: String, icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack { content() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if library.isImporting {
                        ProgressView("Importing music…")
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                    }
                    if let track = playback.currentTrack {
                        Divider()
                        MiniPlayer(track: track, open: { showingPlayer = true })
                    }
                }
                .background(.bar)
            }
            .tabItem { Label(title, systemImage: icon) }
    }
}

private struct PlayerErrorAlert: ViewModifier {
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
    }
}

private struct MiniPlayer: View {
    let track: Track
    let open: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 10) {
                    CoverArt(url: library.artworkURL(for: track))
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.subheadline.weight(.semibold))
                        Text(track.artist).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Now Playing, \(track.title), \(track.artist)")
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            Button(action: playback.next) {
                Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
            }
            .disabled(!playback.queue.hasNext)
            .accessibilityLabel("Next song")
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.vertical, 5)
    }
}

private struct SearchView: View {
    @Environment(LibraryStore.self) private var library
    @State private var query = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches =
            term.isEmpty
            ? []
            : SongOrder.title.sorted(
                library.tracks.filter {
                    [$0.title, $0.artist, $0.album].contains { $0.localizedCaseInsensitiveContains(term) }
                })
        Group {
            if term.isEmpty {
                ContentUnavailableView(
                    "Search your library", systemImage: "magnifyingglass",
                    description: Text("Find a song by title, artist, or album."))
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: term)
            } else {
                List { SongRows(tracks: matches) }.listStyle(.plain)
            }
        }
        .navigationTitle("Search")
        .searchable(
            text: $query, placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Songs, artists, albums")
    }
}
