import Foundation
import PlayerCore
import SwiftUI

struct SmartPlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @State private var creating = false

    var body: some View {
        List {
            Section("Built-in collections") {
                ForEach(BuiltInSmartPlaylist.allCases, id: \.self) { kind in
                    NavigationLink(kind.title) { SmartPlaylistDetail(id: .builtIn(kind)) }
                }
            }
            Section {
                ForEach(library.smartPlaylists) { playlist in
                    NavigationLink(playlist.name) { SmartPlaylistDetail(id: .saved(playlist.id)) }
                }
                Button("New Smart Playlist", systemImage: "plus") { creating = true }
            } header: {
                Text("Your smart playlists")
            } footer: {
                Text(
                    "Smart playlists update from rules. They do not change your manual playlists or make copies of songs."
                )
            }
        }
        .navigationTitle("Smart Playlists")
        .sheet(isPresented: $creating) { SmartPlaylistEditor(original: nil) }
    }
}

struct SmartPlaylistDetail: View {
    let id: SmartCollectionID
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var result: (request: Request, songs: [Track])?
    @State private var editing = false
    @State private var deleting = false

    private enum Recipe: Equatable, Sendable {
        case builtIn(BuiltInSmartPlaylist)
        case saved(SmartPlaylist)
    }

    private struct Request: Equatable, Sendable {
        let recipe: Recipe
        let listening: ListeningLibrary

        func evaluate() throws -> [Track] {
            switch recipe {
            case .builtIn(let kind): try listening.songs(for: kind)
            case .saved(let playlist): try listening.songs(for: playlist)
            }
        }
    }

    var body: some View {
        switch id {
        case .builtIn(let kind):
            detail(title: kind.title, explanation: kind.explanation, recipe: .builtIn(kind))
        case .saved(let id):
            if let playlist = library.smartPlaylists.first(where: { $0.id == id }) {
                detail(
                    title: playlist.name,
                    explanation: playlist.match == .all ? "Matches all rules." : "Matches any rule.",
                    recipe: .saved(playlist)
                )
                .sheet(isPresented: $editing) { SmartPlaylistEditor(original: playlist) }
                .confirmationDialog("Delete this smart playlist?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Delete Smart Playlist", role: .destructive) {
                        library.deleteSmartPlaylist(id)
                        if !library.smartPlaylists.contains(where: { $0.id == id }) { dismiss() }
                    }
                } message: {
                    Text("Your library songs will not be removed.")
                }
            } else {
                ContentUnavailableView("Smart playlist unavailable", systemImage: "music.note.list")
            }
        }
    }

    private func detail(title: String, explanation: String, recipe: Recipe) -> some View {
        let snapshot = library.collectionSnapshot.listeningLibrary
        // Rules depend on starts and dates, not periodic changes to measured listening time.
        let listening = ListeningLibrary(
            tracks: snapshot.tracks, favoriteIDs: snapshot.favoriteIDs,
            totals: snapshot.totals.mapValues { ListeningTotal(plays: $0.plays, lastPlayed: $0.lastPlayed) })
        let request = Request(recipe: recipe, listening: listening)
        let songs = result.flatMap { $0.request == request ? $0.songs : nil }
        return List {
            Text(explanation).font(.subheadline).foregroundStyle(.secondary)
            if let songs {
                if songs.isEmpty {
                    ContentUnavailableView(
                        "No matching songs", systemImage: "music.note.list",
                        description: Text("Only matching local songs and recorded activity appear here."))
                } else {
                    CollectionPlaybackControls(collection: title) { songs }
                    SongRows(tracks: songs)
                }
            } else {
                ProgressView("Finding songs…")
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let songs, !songs.isEmpty { QueueActions { songs } }
                    PinAction(target: .smart(id))
                    if case .saved = recipe {
                        Button("Edit Rules…", systemImage: "slider.horizontal.3") { editing = true }
                        Button("Delete Smart Playlist…", systemImage: "trash", role: .destructive) { deleting = true }
                    }
                } label: {
                    Label("Smart playlist actions", systemImage: "ellipsis.circle")
                }
            }
        }
        .task(id: request) {
            let task = Task.detached(priority: .userInitiated) { try request.evaluate() }
            if let songs = try? await withTaskCancellationHandler(
                operation: { try await task.value }, onCancel: { task.cancel() }),
                !Task.isCancelled
            {
                result = (request, songs)
            }
        }
    }
}

private struct SmartPlaylistEditor: View {
    let original: SmartPlaylist?
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var draftID: UUID
    @State private var name: String
    @State private var match: RuleMatch
    @State private var rules: [RuleDraft]
    @State private var error: String?

    init(original: SmartPlaylist?) {
        self.original = original
        _draftID = State(initialValue: original?.id ?? UUID())
        _name = State(initialValue: original?.name ?? "")
        _match = State(initialValue: original?.match ?? .all)
        _rules = State(initialValue: original?.rules.map(RuleDraft.init) ?? [RuleDraft(.favorite(true))])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Playlist name", text: $name) }
                Section {
                    Picker("Match", selection: $match) {
                        Text("All rules (AND)").tag(RuleMatch.all)
                        Text("Any rule (OR)").tag(RuleMatch.any)
                    }
                    ForEach($rules) { $rule in
                        VStack(alignment: .leading) {
                            Picker("Rule", selection: $rule.field) {
                                ForEach(RuleDraft.Field.allCases, id: \.self) { field in Text(field.rawValue).tag(field)
                                }
                            }
                            if let prompt = rule.field.prompt {
                                TextField(prompt, text: $rule.text)
                                    .keyboardType(rule.field.numeric ? .numberPad : .default)
                                    .accessibilityLabel(prompt)
                            }
                            if rules.count > 1 {
                                let id = rule.id
                                Button("Remove rule", role: .destructive) { rules.removeAll { $0.id == id } }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    if rules.count < SmartPlaylist.maximumRules {
                        Button("Add rule", systemImage: "plus") { rules.append(RuleDraft(.genre(""))) }
                    }
                } footer: {
                    Text(
                        "Metadata uses exact, case-insensitive matches. Listening rules use recorded activity, not private plays. Results are ordered by title."
                    )
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(original == nil ? "New Smart Playlist" : "Edit Smart Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            guard let playlist = try draft() else { return }
                            try library.saveSmartPlaylist(playlist, replacing: original)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled((try? draft()) == nil)
                }
            }
        }
    }

    private func draft() throws -> SmartPlaylist? {
        let values = rules.compactMap(\.value)
        guard values.count == rules.count else { return nil }
        return try SmartPlaylist(id: draftID, name: name, match: match, rules: values)
    }
}

private struct RuleDraft: Identifiable {
    enum Field: String, CaseIterable {
        case artist = "Artist"
        case genre = "Genre"
        case year = "Release year"
        case codec = "Codec"
        case favorite = "Is a favorite"
        case notFavorite = "Is not a favorite"
        case minimumPlays = "Minimum recorded plays"
        case daysSincePlay = "Days since last recorded play"

        var numeric: Bool { self == .year || self == .minimumPlays || self == .daysSincePlay }
        var prompt: String? {
            switch self {
            case .favorite, .notFavorite: nil
            case .minimumPlays: "Plays (0–1,000,000)"
            case .daysSincePlay: "Days (1–36,500)"
            default: rawValue
            }
        }
    }

    let id = UUID()
    var field: Field
    var text: String

    init(_ rule: SmartRule) {
        switch rule {
        case .artist(let v): (field, text) = (.artist, v)
        case .genre(let v): (field, text) = (.genre, v)
        case .year(let v): (field, text) = (.year, String(v))
        case .codec(let v): (field, text) = (.codec, v)
        case .favorite(let v): (field, text) = (v ? .favorite : .notFavorite, "")
        case .minimumPlays(let v): (field, text) = (.minimumPlays, String(v))
        case .daysSincePlay(let v): (field, text) = (.daysSincePlay, String(v))
        }
    }

    var value: SmartRule? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field {
        case .artist: return .artist(input)
        case .genre: return .genre(input)
        case .year: return Int(input).map(SmartRule.year)
        case .codec: return .codec(input)
        case .favorite: return .favorite(true)
        case .notFavorite: return .favorite(false)
        case .minimumPlays: return Int(input).map(SmartRule.minimumPlays)
        case .daysSincePlay: return Int(input).map(SmartRule.daysSincePlay)
        }
    }
}
