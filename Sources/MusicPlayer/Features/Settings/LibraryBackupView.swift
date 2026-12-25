import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryBackupView: View {
    @Environment(LibraryStore.self) private var library
    @State private var export: ExportedJSONDocument?
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var confirming = false
    @State private var preview: LibraryBackup.Preview?
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Button("Export Backup…", systemImage: "square.and.arrow.up", action: prepareExport)
                Button("Choose Backup to Restore…", systemImage: "square.and.arrow.down") {
                    preview = nil
                    message = nil
                    showingImporter = true
                }
            } header: {
                Text("Library organization")
            } footer: {
                Text(
                    "Saves song metadata and overrides, playlists and folders in saved order, favorites and library sort. Audio, covers, lyrics and history are not included. Keep your original audio separately and save the unencrypted backup somewhere private."
                )
            }
            .disabled(work != nil)
            if work != nil {
                HStack {
                    ProgressView()
                    Text("Checking library…")
                    Spacer()
                    Button("Cancel") { work?.cancel() }
                }
            }
            if let preview {
                Section("Restore preview") {
                    LabeledContent(
                        "Songs matched", value: "\(preview.songCount - preview.missing.count) of \(preview.songCount)")
                    LabeledContent("Playlists", value: "\(preview.playlistCount)")
                    LabeledContent("Playlist folders", value: "\(preview.folderCount)")
                    LabeledContent("Favorites", value: "\(preview.favoriteCount)")
                    LabeledContent("Library sort", value: preview.songOrder.rawValue)
                    if preview.restoresTrackMetadata {
                        LabeledContent("Track metadata", value: "Restore local edits")
                    }
                }
                if preview.missing.isEmpty {
                    Section {
                        Button("Replace Library Organization…", role: .destructive) { confirming = true }
                    } footer: {
                        VStack(alignment: .leading) {
                            Text(
                                "Replaces all current playlists, folders, favorites and library sort, including entries not in this backup. Songs, playback settings and listening history stay on this device."
                            )
                            if preview.restoresTrackMetadata {
                                Text(
                                    "Also replaces local metadata overrides on matched songs and fills missing imported tags."
                                )
                            }
                        }
                    }
                } else {
                    Section {
                        ForEach(preview.missing) { song in
                            VStack(alignment: .leading) {
                                Text(verbatim: song.title)
                                Text(verbatim: song.artist).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("Missing originals (\(preview.missing.count))")
                    } footer: {
                        Text(
                            "Import the exact original files, then choose the backup again. If a missing song is already listed in Library, export your current organization before removing the broken entry and reimporting its original."
                        )
                    }
                }
            }
            if let message { Text(verbatim: message) }
        }
        .navigationTitle("Library Backup")
        .fileExporter(
            isPresented: $showingExporter, document: export, contentType: .json,
            defaultFilename: "Fermata Library Backup"
        ) { result in
            export = nil
            switch result {
            case .success: message = "Backup exported."
            case .failure(let error): report(error)
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): preparePreview(url)
            case .failure(let error): report(error)
            }
        }
        .confirmationDialog(
            "Restore library organization?", isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Replace Organization", role: .destructive) {
                guard let preview else { return }
                do {
                    try library.restore(preview)
                    message = "Library organization restored."
                } catch { report(error) }
                self.preview = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This replaces \(library.playlists.count) current playlists, \(library.folders.count) folders and \(library.favoriteIDs.count) favorites. No audio files will be added, changed or removed."
            )
        }
        .onDisappear { work?.cancel() }
    }

    private func prepareExport() {
        start {
            let bytes = try await library.exportBackup()
            try Task.checkCancellation()
            export = ExportedJSONDocument(bytes: bytes)
            showingExporter = true
        }
    }

    private func preparePreview(_ url: URL) {
        start {
            let checked = try await library.previewBackup(at: url)
            try Task.checkCancellation()
            preview = checked
        }
    }

    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        message = nil
        preview = nil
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
