import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let library: LibraryStore
    let playback: PlaybackService

    @Environment(\.colorScheme) private var colorScheme
    private var displayPreferences = LibraryDisplayPreferences()
    @State private var importing = false
    @State private var showingPlayer = false
    @State private var showingImportReport = false
    @State private var query = ""

    var body: some View {
        tabs
            .fileImporter(
                isPresented: $importing, allowedContentTypes: [.audio, .folder],
                allowsMultipleSelection: true
            ) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let urls):
                        library.importFiles(urls)
                        showingImportReport = library.importReport != nil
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
            .sheet(isPresented: $showingImportReport) {
                ImportReportView()
                    .presentationDragIndicator(.visible)
            }
            .modifier(PlayerErrorAlert(enabled: !showingPlayer && !showingImportReport))
            .environment(library)
            .environment(playback)
            .environment(\.libraryDisplay, displayPreferences.options)
            .tint(colorScheme == .dark ? AppAccent.dark : AppAccent.light)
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
            Tab("Library", systemImage: "books.vertical") {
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
        .tabViewBottomAccessory(isEnabled: playback.currentTrack != nil || library.importReport != nil) {
            NativePlayerAccessory(
                open: { showingPlayer = true }, showImport: { showingImportReport = true })
        }
    }

    private var legacyTabs: some View {
        TabView {
            legacyTab("Library", icon: "books.vertical") {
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
                if library.importReport != nil || playback.currentTrack != nil {
                    VStack(spacing: 0) {
                        ImportStatus(open: { showingImportReport = true })
                        if let track = playback.currentTrack {
                            if library.importReport != nil { Divider().accessibilityHidden(true) }
                            MiniPlayer(track: track, open: { showingPlayer = true })
                        }
                    }
                    .background(.bar)
                }
            }
            .tabItem { Label(title, systemImage: icon) }
    }
}

/// The app accent: indigo in light appearance, lavender on dark surfaces such as Now Playing.
enum AppAccent {
    static let light = Color(red: 84.0 / 255, green: 80.0 / 255, blue: 120.0 / 255)
    static let dark = Color(red: 201.0 / 255, green: 198.0 / 255, blue: 241.0 / 255)
}

@available(iOS 26.1, *)
private struct NativePlayerAccessory: View {
    let open: () -> Void
    let showImport: () -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    private var compact: Bool { placement == .inline }

    var body: some View {
        if let track = playback.currentTrack {
            HStack(spacing: 0) {
                ImportStatus(open: showImport, compact: true)
                MiniPlayer(track: track, open: open, compact: compact)
            }
        } else {
            ImportStatus(open: showImport)
        }
    }
}

private struct ImportStatus: View {
    let open: () -> Void
    var compact = false
    @Environment(LibraryStore.self) private var library

    var body: some View {
        if let report = library.importReport {
            Button(action: open) {
                HStack(spacing: 6) {
                    if library.isImporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "tray")
                    }
                    if !compact {
                        Text(status(report))
                            .font(.subheadline)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(status(report))
            .accessibilityHint("Open import progress and results")
        }
    }

    private func status(_ report: ImportReport) -> String {
        if !library.isImporting { return "Import results" }
        if library.isCancellingImport { return "Stopping import…" }
        if let total = report.total { return "Importing: \(report.processed) / \(total)" }
        return "Finding audio files…"
    }
}

private struct ImportReportView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let report = library.importReport {
                    Section {
                        if library.isImporting {
                            if let total = report.total, total > 0 {
                                ProgressView(value: Double(report.processed), total: Double(total)) {
                                    Text("\(report.processed) of \(total) processed")
                                }
                            } else {
                                ProgressView("Finding audio files…")
                            }
                            Button(library.isCancellingImport ? "Stopping…" : "Cancel import", role: .destructive) {
                                library.cancelImport()
                            }
                            .disabled(library.isCancellingImport)
                        } else {
                            Text(report.incompleteScan || report.cancelled > 0 ? "Import stopped." : "Import finished.")
                                .font(.headline)
                            if report.incompleteScan {
                                Text("The scan was interrupted. Unseen files are not counted.")
                            }
                        }
                        if report.limitReached {
                            Text("The folder scan reached its entry limit. Select smaller folders to import the rest.")
                        }
                    }
                    Section("Results") {
                        LabeledContent("Imported", value: report.imported.formatted())
                        LabeledContent("Duplicates", value: report.duplicates.formatted())
                        LabeledContent("Unsupported", value: report.unsupported.formatted())
                        LabeledContent("Failed", value: report.failed.formatted())
                        LabeledContent("Cancelled", value: report.cancelled.formatted())
                    }
                    if report.failed > 0 {
                        Section("Files and storage") {
                            Text(
                                "Some items could not be read or saved. Check Files access and available storage. Unreadable folder contents are not counted."
                            )
                            if let failure = report.firstFailure {
                                Text(failure).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Import music")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(library.isImporting ? "Close" : "Done") {
                        library.dismissImportReport()
                        dismiss()
                    }
                }
            }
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
                            .frame(width: compact ? 34 : 42, height: compact ? 34 : 42)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.subheadline.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        if !compact {
                            Text(track.artist).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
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
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            if !compact && !typeSize.isAccessibilitySize {
                Button(action: playback.next) {
                    Image(systemName: "forward.end.fill")
                        .foregroundStyle(playback.queue.hasNext ? Color.primary : Color.secondary)
                        .frame(width: 44, height: 44)
                }
                .disabled(!playback.queue.hasNext)
                .accessibilityLabel("Next song")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) {
            if !compact {
                MiniPlayerProgress()
                    .padding(.horizontal, 12)
                    .allowsHitTesting(false)
            }
        }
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

    @concurrent
    func search() async throws -> SearchResults {
        var matches: [Track] = []
        var artistMatches: [Track] = []
        var albumMatches: Set<AlbumKey> = []
        for track in tracks {
            try Task.checkCancellation()
            guard track.matches(term) else { continue }
            matches.append(track)
            if track.artist.localizedCaseInsensitiveContains(term) {
                artistMatches.append(track)
                albumMatches.insert(AlbumKey(track))
            } else if track.album.localizedCaseInsensitiveContains(term)
                || track.albumTags?.artist?.localizedCaseInsensitiveContains(term) == true
            {
                albumMatches.insert(AlbumKey(track))
            }
        }
        try Task.checkCancellation()
        let songs = SongOrder.title.sorted(matches)
        try Task.checkCancellation()
        let artists = artistCounts(in: artistMatches)
        try Task.checkCancellation()
        let albums = AlbumKey.representatives(in: tracks.lazy.filter { albumMatches.contains(AlbumKey($0)) })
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
                    description: Text("Find a song, album, or artist."))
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
                let value = try await request.search()
                // A cancelled search must not overwrite the results of the one that replaced it.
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
                                artistLink(artist.key, songCount: artist.value)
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
                .listSectionSpacing(.compact)
            }
        }
    }
}
