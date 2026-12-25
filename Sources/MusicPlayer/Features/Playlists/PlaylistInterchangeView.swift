import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct PlaylistImportView: View {
    let folderID: UUID?
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var preview: PlaylistFiles.Preview?
    @State private var chosen: [Int: UUID] = [:]
    @State private var name = ""
    @State private var picker = false
    @State private var choosingFolder = false
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    private var fileTypes: [UTType] {
        [
            UTType(filenameExtension: "m3u") ?? .plainText,
            UTType(filenameExtension: "m3u8") ?? .plainText,
            .json,
            .plainText,
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Choose Playlist File…", systemImage: "doc") {
                        choosingFolder = false
                        picker = true
                    }
                    if let preview, preview.document.entries.contains(where: { $0.relativePath != nil }) {
                        Button("Match Using Media Folder…", systemImage: "folder") {
                            choosingFolder = true
                            picker = true
                        }
                    }
                } footer: {
                    Text(
                        "Choose an M3U/M3U8 or Fermata playlist JSON. A selected folder may be used to match existing library songs by bytes. No audio is copied; import missing audio in Library first. Selecting another folder recalculates matches."
                    )
                }
                .disabled(work != nil)
                if work != nil {
                    HStack {
                        ProgressView()
                        Text("Checking playlist…")
                        Spacer()
                        Button("Cancel") { work?.cancel() }
                    }
                }
                if let preview {
                    previewSections(preview).disabled(work != nil)
                }
                if let message { Text(verbatim: message) }
            }
            .navigationTitle("Import Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fileImporter(isPresented: $picker, allowedContentTypes: choosingFolder ? [.folder] : fileTypes) { result in
                switch result {
                case .success(let url):
                    if choosingFolder, let preview {
                        start {
                            let updated = try await library.previewPlaylist(preview.document, mediaFolder: url)
                            try Task.checkCancellation()
                            apply(updated, resetName: false)
                        }
                    } else {
                        start {
                            let document = try await PlaylistFiles.read(url)
                            let updated = try await library.previewPlaylist(document)
                            try Task.checkCancellation()
                            apply(updated, resetName: true)
                        }
                    }
                case .failure(let error): report(error)
                }
            }
            .onDisappear { work?.cancel() }
        }
    }

    @ViewBuilder
    private func previewSections(_ preview: PlaylistFiles.Preview) -> some View {
        let tracks = Dictionary(uniqueKeysWithValues: preview.tracks.map { ($0.id, $0) })
        let missing = preview.matches.filter { $0 == .missing }.count
        let ambiguous = preview.matches.filter { $0 == .ambiguous }.count
        let unsupported = preview.matches.filter { $0 == .unsupported }.count
        Section("Preview") {
            TextField("Playlist name", text: $name)
            LabeledContent("Matched", value: "\(chosen.count) / \(preview.document.entries.count)")
            LabeledContent("Initially missing", value: "\(missing)")
            LabeledContent("Initially ambiguous", value: "\(ambiguous)")
            LabeledContent("Unsupported references", value: "\(unsupported)")
        }
        Section("Entries") {
            ForEach(preview.document.entries) { entry in
                NavigationLink {
                    PlaylistEntryMatchView(tracks: preview.tracks, selected: chosen[entry.id]) { id in
                        chosen[entry.id] = id
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: entry.label)
                        if let id = chosen[entry.id], let track = tracks[id] {
                            Text(verbatim: "\(track.title) · \(track.artist)")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Text(matchLabel(preview.matches[entry.id])).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        Section {
            Button("Create Playlist (\(chosen.count) entries)") {
                do {
                    let ids = preview.document.entries.compactMap { chosen[$0.id] }
                    try library.createImportedPlaylist(named: name, in: folderID, trackIDs: ids, preview: preview)
                    dismiss()
                } catch { report(error) }
            }
            .disabled(chosen.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } footer: {
            Text(
                "Only selected matches are saved. Unmatched or skipped entries are omitted; order and repeated entries are preserved. The current queue, existing playlists and audio files are unchanged."
            )
        }
    }

    private func matchLabel(_ match: PlaylistInterchange.Match) -> String {
        switch match {
        case .matched: "Skipped"
        case .missing: "Missing — choose a local song"
        case .ambiguous: "Ambiguous — choose a local song"
        case .unsupported: "Unsupported — choose a local replacement or skip"
        }
    }

    private func apply(_ result: PlaylistFiles.Preview, resetName: Bool) {
        preview = result
        if resetName { name = result.document.name }
        chosen = Dictionary(
            uniqueKeysWithValues: result.matches.enumerated().compactMap { index, match in
                match.trackID.map { (index, $0) }
            })
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        message = nil
        work = Task {
            defer { work = nil }
            do { try await operation() } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
        message = error.localizedDescription
    }
}

private struct PlaylistEntryMatchView: View {
    let tracks: [Track]
    let selected: UUID?
    let didSelect: (UUID?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScopedTrackSearch(tracks: tracks) { _, scopes in
            List {
                Button("Skip Entry", role: .destructive) { choose(nil) }
                ForEach(scopes.results) { track in
                    Button {
                        choose(track.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(verbatim: track.title)
                                Text(verbatim: track.artist).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected == track.id { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityAddTraits(selected == track.id ? .isSelected : [])
                }
            }
            .navigationTitle("Choose Local Song")
        }
    }

    private func choose(_ id: UUID?) {
        didSelect(id)
        dismiss()
    }
}

struct PlaylistExportView: View {
    let playlist: Playlist
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var folderPicker = false
    @State private var showingExporter = false
    @State private var document: ExportedJSONDocument?
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Export Playlist JSON…", systemImage: "doc", action: exportJSON)
                    Button("Export M3U8 to Media Folder…", systemImage: "folder") { folderPicker = true }
                } footer: {
                    Text(
                        "JSON stores ordered song identities and fingerprints for Fermata round trips. M3U8 is written inside a folder you select that already contains matching copies of every song. Neither option includes audio. No file is overwritten by M3U8 export."
                    )
                }
                .disabled(work != nil)
                if work != nil {
                    HStack {
                        ProgressView()
                        Text("Checking original bytes…")
                        Spacer()
                        Button("Cancel") { work?.cancel() }
                    }
                }
                if let message { Text(verbatim: message) }
            }
            .navigationTitle("Export Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .fileExporter(
                isPresented: $showingExporter, document: document, contentType: .json,
                defaultFilename: "Fermata Playlist"
            ) { result in
                document = nil
                switch result {
                case .success: message = "Playlist JSON exported."
                case .failure(let error): report(error)
                }
            }
            .fileImporter(isPresented: $folderPicker, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    start {
                        let saved = try await library.exportPlaylistM3U(playlist.id, to: url)
                        message = "Saved \(saved.lastPathComponent)."
                    }
                case .failure(let error): report(error)
                }
            }
            .onDisappear { work?.cancel() }
        }
    }

    private func exportJSON() {
        start {
            let bytes = try await library.exportPlaylistManifest(playlist.id)
            try Task.checkCancellation()
            document = ExportedJSONDocument(bytes: bytes)
            showingExporter = true
        }
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        message = nil
        work = Task {
            defer { work = nil }
            do { try await operation() } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        guard !(error is CancellationError), (error as? CocoaError)?.code != .userCancelled else { return }
        message = error.localizedDescription
    }
}
