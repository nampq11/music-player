import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct AppRootView: View {
    let library: LibraryStore
    let playback: PlaybackService

    @Environment(\.colorScheme) private var colorScheme
    private var displayPreferences = LibraryDisplayPreferences()
    @State private var importing = false
    @State private var showingPlayer = false
    @State private var showingImportReport = false
    @State private var query = ""
    @State private var recentQueries = RecentTrackSearches()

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
                NavigationStack { searchTab }
            }
        }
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
                searchTab
            }
        }
    }

    // Scope the global search field to its own tab on both OS layouts.
    private var searchTab: some View {
        SearchView(query: $query, recentQueries: $recentQueries)
            .searchable(
                text: $query, placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Songs, albums, artists"
            )
            .onSubmit(of: .search) {
                recentQueries.submit(query, privateListening: library.privateListening)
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
