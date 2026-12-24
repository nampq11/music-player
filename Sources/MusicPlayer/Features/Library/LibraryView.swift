import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let library: LibraryStore
    let playback: PlaybackService

    @Environment(\.colorScheme) private var colorScheme
    @State private var importing = false
    @State private var showingPlayer = false
    @State private var query = ""

    var body: some View {
        tabs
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
            }
            .modifier(PlayerErrorAlert(enabled: !showingPlayer))
            .environment(library)
            .environment(playback)
            .tint(
                colorScheme == .dark
                    ? Color(red: 0.79, green: 0.80, blue: 0.96)
                    : Color(red: 0.31, green: 0.32, blue: 0.47))
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 26.1, *) {
            modernTabs
        } else {
            legacyTabs
        }
    }

    @available(iOS 26.1, *)
    private var modernTabs: some View {
        TabView {
            Tab("Library", systemImage: "music.note.house") {
                NavigationStack { LibraryBrowser { importing = true } }
            }
            Tab("Playlists", systemImage: "music.note.list") {
                NavigationStack { PlaylistsView() }
            }
            Tab(role: .search) {
                NavigationStack { SearchView(query: query) }
            }
        }
        .searchable(text: $query, prompt: "Songs, artists, albums")
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: playback.currentTrack != nil || library.isImporting) {
            NativePlayerAccessory(open: { showingPlayer = true })
        }
    }

    private var legacyTabs: some View {
        TabView {
            legacyTab("Library", icon: "music.note.house") {
                LibraryBrowser { importing = true }
            }
            legacyTab("Playlists", icon: "music.note.list") {
                PlaylistsView()
            }
            legacyTab("Search", icon: "magnifyingglass") {
                SearchView(query: query)
                    .searchable(
                        text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Songs, artists, albums")
            }
        }
    }

    private func legacyTab<Content: View>(
        _ title: String, icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack { content() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if library.isImporting || playback.currentTrack != nil {
                    VStack(spacing: 0) {
                        ImportStatus()
                        if let track = playback.currentTrack {
                            Divider()
                            MiniPlayer(track: track, open: { showingPlayer = true })
                        }
                    }
                    .background(.bar)
                }
            }
            .tabItem { Label(title, systemImage: icon) }
    }
}

@available(iOS 26.1, *)
private struct NativePlayerAccessory: View {
    let open: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    private var compact: Bool { placement == .inline }

    var body: some View {
        if let track = playback.currentTrack {
            HStack(spacing: 0) {
                if library.isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, 8)
                        .accessibilityLabel("Importing music")
                }
                MiniPlayer(track: track, open: open, compact: compact)
            }
        } else {
            ImportStatus()
        }
    }
}

private struct ImportStatus: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        if library.isImporting {
            ProgressView("Importing music…")
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
        }
    }
}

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
    }
}

private struct MiniPlayer: View {
    let track: Track
    let open: () -> Void
    var compact = false

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 8) {
                    if !compact || !typeSize.isAccessibilitySize {
                        CoverArt(url: library.artworkURL(for: track))
                            .frame(width: compact ? 34 : 44, height: compact ? 34 : 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.subheadline.weight(.semibold))
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        if !compact {
                            Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            MiniPlayerProgress()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Now Playing, \(track.title), \(track.artist)")
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            if !compact && !typeSize.isAccessibilitySize {
                Button(action: playback.next) {
                    Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                }
                .disabled(!playback.queue.hasNext)
                .accessibilityLabel("Next song")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, 4)
    }
}

private struct MiniPlayerProgress: View {
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        if playback.duration > 0 {
            ProgressView(value: min(max(0, playback.position), playback.duration), total: playback.duration)
                .progressViewStyle(.linear)
                .accessibilityHidden(true)
        }
    }
}

private struct SearchRequest: Equatable, Sendable {
    let term: String
    let tracks: [Track]

    func search() throws -> SearchResults {
        var matches: [Track] = []
        var artistCounts: [String: Int] = [:]
        var albumMatches: [Track] = []
        for track in tracks {
            try Task.checkCancellation()
            let artistMatches = track.artist.localizedCaseInsensitiveContains(term)
            let albumMatchesTerm = track.album.localizedCaseInsensitiveContains(term)
            if artistMatches || albumMatchesTerm || track.title.localizedCaseInsensitiveContains(term) {
                matches.append(track)
            }
            if artistMatches { artistCounts[track.artist, default: 0] += 1 }
            if artistMatches || albumMatchesTerm { albumMatches.append(track) }
        }
        try Task.checkCancellation()
        let songs = SongOrder.title.sorted(matches)
        try Task.checkCancellation()
        let artists = artistCounts.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        let albums = AlbumKey.representatives(in: albumMatches)
        try Task.checkCancellation()
        return SearchResults(request: self, songs: songs, artists: artists, albums: albums)
    }
}

private struct SearchResults: Sendable {
    let request: SearchRequest
    let songs: [Track]
    let artists: [(key: String, value: Int)]
    let albums: [(key: AlbumKey, value: Track)]
}

private struct SearchView: View {
    let query: String
    @Environment(LibraryStore.self) private var library
    @State private var results: SearchResults?

    var body: some View {
        let request = SearchRequest(
            term: query.trimmingCharacters(in: .whitespacesAndNewlines), tracks: library.tracks)
        Group {
            if request.term.isEmpty {
                ContentUnavailableView(
                    "Search your library", systemImage: "magnifyingglass",
                    description: Text("Find a song by title, artist, or album."))
            } else if let results, results.request == request {
                resultList(results)
            } else {
                ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Search")
        .task(id: request) {
            results = nil
            guard !request.term.isEmpty else { return }
            // Do not sort a large local library on the main actor for every keystroke.
            do {
                try await Task.sleep(for: .milliseconds(120))
                let operation = Task.detached(priority: .userInitiated) { try request.search() }
                let value = try await withTaskCancellationHandler {
                    try await operation.value
                } onCancel: {
                    operation.cancel()
                }
                try Task.checkCancellation()
                results = value
            } catch {
                // The only throwing operations are cancellation checks and the typing debounce.
            }
        }
    }

    private func resultList(_ results: SearchResults) -> some View {
        Group {
            if results.songs.isEmpty {
                ContentUnavailableView.search(text: results.request.term)
            } else {
                List {
                    Section("Songs") {
                        SongRows(tracks: results.songs)
                    }
                    if !results.artists.isEmpty {
                        Section("Artists") {
                            ForEach(results.artists, id: \.key) { artist in
                                NavigationLink {
                                    SongCollection(kind: .artist(artist.key))
                                } label: {
                                    ArtistLabel(name: artist.key, songCount: artist.value)
                                }
                            }
                        }
                    }
                    if !results.albums.isEmpty {
                        Section("Albums") {
                            ForEach(results.albums, id: \.key) { album in
                                NavigationLink {
                                    SongCollection(kind: .album(album.key))
                                } label: {
                                    AlbumLabel(album: album.key, artwork: library.artworkURL(for: album.value))
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
