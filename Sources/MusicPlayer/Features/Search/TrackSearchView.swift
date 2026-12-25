import Foundation
import PlayerCore
import SwiftUI

private struct SearchOptions: Equatable {
    var artist = ""
    var album = ""
    var genre = ""
    var year = ""
    var codec = ""
    var format = ""
    var minimum = ""
    var maximum = ""
    var favoritesOnly = false
    var useDate = false
    var date = Date.now

    var filters: [TrackFilter]? {
        let fields: [(String, (String) -> TrackFilter)] = [
            (artist, TrackFilter.artist), (album, TrackFilter.album), (genre, TrackFilter.genre),
            (codec, TrackFilter.codec), (format, TrackFilter.format),
        ]
        var result = fields.compactMap { field, rule -> TrackFilter? in
            let value = field.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : rule(value)
        }
        if !year.isEmpty {
            guard let value = Int(year) else { return nil }
            result.append(.year(value))
        }
        if !minimum.isEmpty || !maximum.isEmpty {
            let low = Double(minimum)
            let high = Double(maximum)
            guard minimum.isEmpty || low != nil, maximum.isEmpty || high != nil else { return nil }
            result.append(.duration(min: low, max: high))
        }
        if favoritesOnly { result.append(.favorite(true)) }
        if useDate { result.append(.addedSince(Calendar.current.startOfDay(for: date))) }
        return result.allSatisfy(\.isValid) ? result : nil
    }
}

/// Offer observed property names so a listener need not guess AVFoundation’s codec labels.
private struct SearchTagChoices: Sendable {
    var genres: [String] = []
    var codecs: [String] = []
    var formats: [String] = []

    @concurrent
    static func load(_ tracks: [Track]) async throws -> Self {
        var genres: Set<String> = []
        var codecs: Set<String> = []
        var formats: Set<String> = []
        for (offset, track) in tracks.enumerated() {
            if offset.isMultiple(of: 32) { try Task.checkCancellation() }
            // Text input remains available for rare values outside the short suggestion menus.
            if genres.count < 64, let genre = track.genre { genres.insert(genre) }
            if codecs.count < 64, let codec = track.codec { codecs.insert(codec) }
            if formats.count < 64 { formats.insert(track.format) }
        }
        return Self(genres: genres.sorted(), codecs: codecs.sorted(), formats: formats.sorted())
    }
}

private struct SearchOptionsEditor: View {
    let tracks: [Track]
    @State private var choices = SearchTagChoices()
    @Environment(\.dismiss) private var dismiss
    @State var options: SearchOptions
    @State var sort: TrackQuerySort
    let apply: (SearchOptions, TrackQuerySort) -> Void

    init(
        tracks: [Track], options: SearchOptions, sort: TrackQuerySort,
        apply: @escaping (SearchOptions, TrackQuerySort) -> Void
    ) {
        self.tracks = tracks
        _options = State(initialValue: options)
        _sort = State(initialValue: sort)
        self.apply = apply
    }

    var body: some View {
        let validFilters = options.filters != nil
        NavigationStack {
            Form {
                Picker("Sort by", selection: $sort) {
                    ForEach(TrackQuerySort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Section {
                    TextField("Artist", text: $options.artist)
                    TextField("Album", text: $options.album)
                    tagField("Genre", text: $options.genre, choices: choices.genres)
                    TextField("Release year", text: $options.year).keyboardType(.numberPad)
                    Toggle("Favorites only", isOn: $options.favoritesOnly)
                } header: {
                    Text("Match all filters")
                } footer: {
                    Text("Use complete tag names. Accents and capitalization do not matter. Missing tags do not match.")
                }
                Section("Audio properties") {
                    tagField("Codec", text: $options.codec, choices: choices.codecs)
                    tagField("Format", text: $options.format, choices: choices.formats)
                    TextField("Minimum seconds", text: $options.minimum).keyboardType(.numberPad)
                    TextField("Maximum seconds", text: $options.maximum).keyboardType(.numberPad)
                }
                Section {
                    Toggle("Added on or after", isOn: $options.useDate)
                    if options.useDate {
                        DatePicker("Import date", selection: $options.date, displayedComponents: .date)
                    }
                }
                if !validFilters {
                    Text(
                        "Use a four-digit year, valid tag names, and nonnegative seconds with minimum no greater than maximum."
                    )
                    .foregroundStyle(.secondary)
                }
                Button("Clear filters") { options = SearchOptions() }
            }
            .navigationTitle("Search options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        apply(options, sort)
                        dismiss()
                    }.disabled(!validFilters)
                }
            }
        }
        .task(id: tracks) {
            if let loaded = try? await SearchTagChoices.load(tracks), !Task.isCancelled { choices = loaded }
        }
    }

    private func tagField(_ title: String, text: Binding<String>, choices: [String]) -> some View {
        HStack {
            TextField(title, text: text)
            if !choices.isEmpty {
                Menu {
                    ForEach(choices, id: \.self) { value in Button(value) { text.wrappedValue = value } }
                } label: {
                    Label("Choose \(title.lowercased())", systemImage: "list.bullet")
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }
}

private struct TrackSearchRequest: Equatable, Sendable {
    let query: TrackQuery
    let tracks: [Track]
    let favorites: Set<UUID>
    let grouped: Bool

    @concurrent
    func run() async throws -> TrackSearchResult {
        let scopes = try query.playbackScopes(in: tracks, favoriteIDs: favorites)
        var result = TrackSearchResult(request: self, scopes: scopes)
        if grouped {
            var artists: Set<String> = []
            var albums: Set<AlbumKey> = []
            for (index, track) in scopes.results.enumerated() {
                if index.isMultiple(of: 32) { try Task.checkCancellation() }
                artists.insert(track.artist)
                albums.insert(AlbumKey(track))
            }
            let matchingArtists = try Set(
                artists.filter {
                    try Task.checkCancellation()
                    return query.matchesLabel($0)
                })
            let albumsByPerformer = Set(
                scopes.results.lazy.filter { matchingArtists.contains($0.artist) }.map(AlbumKey.init))
            let matchingAlbums = try Set(
                albums.filter {
                    try Task.checkCancellation()
                    return query.matchesLabel($0.name) || query.matchesLabel($0.artist)
                        || albumsByPerformer.contains($0)
                })
            result.artists = artistCounts(in: scopes.results.lazy.filter { matchingArtists.contains($0.artist) })
            try Task.checkCancellation()
            result.albums = AlbumKey.representatives(
                in: scopes.results.lazy.filter { matchingAlbums.contains(AlbumKey($0)) })
        }
        try Task.checkCancellation()
        return result
    }
}

private struct TrackSearchResult: Sendable {
    let request: TrackSearchRequest
    let scopes: TrackSearchScopes
    var artists: [(key: String, value: Int)] = []
    var albums: [(key: AlbumKey, value: Track)] = []
}

private struct TrackSearchSurface<Content: View>: View {
    let tracks: [Track]
    let text: String
    let grouped: Bool
    @ViewBuilder let content: (TrackQuery, TrackSearchResult) -> Content
    @Environment(LibraryStore.self) private var library
    @AppStorage private var sort: TrackQuerySort
    @State private var options = SearchOptions()
    @State private var showingOptions = false
    @State private var result: TrackSearchResult?

    init(
        tracks: [Track], text: String, grouped: Bool = false, membership: Bool = false,
        @ViewBuilder content: @escaping (TrackQuery, TrackSearchResult) -> Content
    ) {
        self.tracks = tracks
        self.text = text
        self.grouped = grouped
        self.content = content
        let key = grouped ? "globalSearchSort" : (membership ? "membershipSearchSort" : "collectionSearchSort")
        _sort = AppStorage(wrappedValue: membership ? .title : .relevance, key)
    }

    var body: some View {
        let query = TrackQuery(text: text, filters: options.filters ?? [], sort: sort)
        // Favoriting a result must not dismiss or recompute an unrelated search.
        let favorites = sort == .favorites || options.favoritesOnly ? library.favoriteIDs : []
        let request = TrackSearchRequest(query: query, tracks: tracks, favorites: favorites, grouped: grouped)
        let immediate = !query.isFiltered && (sort == .relevance || sort == .collection)
        Group {
            if query.textIsTooLong {
                ContentUnavailableView(
                    "Search text is too long", systemImage: "magnifyingglass",
                    description: Text("Try a shorter song, album, or artist name."))
            } else if grouped && !query.isFiltered {
                content(query, TrackSearchResult(request: request, scopes: .init(results: [], fullCollection: tracks)))
            } else if immediate {
                content(
                    query, TrackSearchResult(request: request, scopes: .init(results: tracks, fullCollection: tracks)))
            } else if let result, result.request == request {
                content(query, result)
            } else {
                ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingOptions = true
                } label: {
                    Label(
                        "Search options",
                        systemImage: query.filters.isEmpty
                            ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityValue("\(query.filters.count) active filters, \(sort.rawValue)")
            }
        }
        .sheet(isPresented: $showingOptions) {
            SearchOptionsEditor(tracks: tracks, options: options, sort: sort) { choice, order in
                options = choice
                sort = order
            }
        }
        .task(id: request) {
            result = nil
            guard !query.textIsTooLong, !immediate, !grouped || query.isFiltered else { return }
            do {
                if !text.isEmpty { try await Task.sleep(for: .milliseconds(120)) }
                let next = try await request.run()
                try Task.checkCancellation()
                result = next
            } catch is CancellationError {
                // A newer query or catalog revision owns the next result.
            } catch { library.errorMessage = error.localizedDescription }
        }
    }
}

struct ScopedTrackSearch<Content: View>: View {
    let tracks: [Track]
    var membership = false
    @ViewBuilder let content: (TrackQuery, TrackSearchScopes) -> Content
    @State private var text = ""

    var body: some View {
        TrackSearchSurface(tracks: tracks, text: text, membership: membership) { query, result in
            content(query, result.scopes)
        }
        .searchable(text: $text, prompt: membership ? "Find songs to add" : "Find in this collection")
        .submitScope()
    }
}

/// Queue replacement happens only inside these buttons, never while applying filters.
struct ScopePlaybackControls: View {
    let name: String
    let scopes: TrackSearchScopes
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout =
            typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            Button("Play Results", systemImage: "play.fill") {
                playback.playCollection(scopes.results, shuffled: false)
            }
            .disabled(scopes.results.isEmpty)
            .accessibilityLabel("Play Results, \(songCountLabel(scopes.results.count))")
            Button("Play Full Collection") {
                playback.playCollection(scopes.fullCollection, shuffled: false)
            }
            .disabled(scopes.fullCollection.isEmpty)
            .accessibilityLabel("Play Full Collection, \(name), \(songCountLabel(scopes.fullCollection.count))")
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}

struct SearchView: View {
    @Binding var query: String
    @Binding var recentQueries: RecentTrackSearches
    @Environment(LibraryStore.self) private var library

    var body: some View {
        TrackSearchSurface(tracks: library.tracks, text: query, grouped: true) { request, results in
            List {
                if !request.isFiltered {
                    recentSearches
                } else {
                    ScopePlaybackControls(name: "Library", scopes: results.scopes)
                    if results.scopes.results.isEmpty {
                        ContentUnavailableView.search(text: query)
                    } else {
                        Section("Songs") { SongRows(tracks: results.scopes.results) }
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
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(.compact)
        }
        .modifier(RootNavigationTitle(title: "Search"))
    }

    @ViewBuilder private var recentSearches: some View {
        if recentQueries.terms.isEmpty {
            ContentUnavailableView(
                "Search your library", systemImage: "magnifyingglass",
                description: Text("Find a song, album, or artist, or open Search options to filter by tag.")
            )
            .listRowSeparator(.hidden)
        } else {
            Section {
                ForEach(recentQueries.terms, id: \.self) { term in
                    Button {
                        query = term
                    } label: {
                        HStack {
                            Label(term, systemImage: "clock")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text("Recent Searches")
                    Spacer()
                    Button("Clear") { recentQueries.clear() }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Clear recent searches")
                }
                .textCase(nil)
            }
        }
    }
}
