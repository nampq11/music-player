import Foundation
import PlayerCore
import SwiftUI

struct LibraryStorageView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection = Set<UUID>()
    @State private var pendingRemoval = Set<UUID>()
    @State private var confirmingRemoval = false
    @State private var refresh = 0
    // An absent result is still loading; a completed result without usage is a failed scan.
    @State private var completedScan: (request: ScanRequest, usage: LibraryStorageUsage?)?

    private struct ScanRequest: Equatable, Sendable {
        let tracks: [Track]
        let cleaning: Bool
        let refresh: Int
    }

    var body: some View {
        let request = ScanRequest(tracks: library.tracks, cleaning: library.isRemovingTracks, refresh: refresh)
        let completed = completedScan.flatMap { $0.request == request ? $0 : nil }
        let usage = completed?.usage
        let scanFailed = completed != nil && usage == nil
        List(selection: $selection) {
            Section {
                if request.cleaning {
                    ProgressView("Removing stored copies…")
                } else if let usage {
                    LabeledContent("Total", value: size(usage.totalBytes))
                        .font(.headline)
                    LabeledContent("Audio", value: size(usage.audioBytes))
                    LabeledContent("Artwork", value: size(usage.artworkBytes))
                    if usage.lyricsBytes > 0 {
                        LabeledContent("Lyrics", value: size(usage.lyricsBytes))
                    }
                    LabeledContent("Catalog and queue", value: size(usage.catalogBytes))
                    if usage.unindexedBytes > 0 {
                        LabeledContent("Unindexed UUID files", value: size(usage.unindexedBytes))
                    }
                    if usage.unavailableEntries > 0 || usage.audioBytesByTrack.count != request.tracks.count {
                        Text("Missing or unsafe files are not counted.").foregroundStyle(.secondary)
                    }
                    Button("Refresh") { refresh += 1 }
                } else if scanFailed {
                    Text("Storage usage could not be read.").foregroundStyle(.secondary)
                    Button("Try Again") { refresh += 1 }
                } else {
                    ProgressView("Calculating storage usage…")
                }
            } header: {
                Text("Recognized library files")
            } footer: {
                Text(
                    "Logical file sizes, not device allocation. Unknown files and links are excluded. Unindexed UUID-named files are reported, never automatically deleted."
                )
            }
            Section {
                NavigationLink {
                    LibraryAuditView()
                } label: {
                    Label("Check Library", systemImage: "checkmark.shield")
                }
            } footer: {
                Text("Inspect the local catalog and files without repairing, deleting or rewriting anything.")
            }
            Section {
                if request.tracks.isEmpty {
                    Text("No songs in the library.").foregroundStyle(.secondary)
                } else {
                    ForEach(request.tracks) { track in
                        trackRow(
                            track, bytes: usage?.audioBytesByTrack[track.id], checking: usage == nil && !scanFailed
                        )
                        .tag(track.id)
                    }
                }
            } header: {
                Text("Songs (\(request.tracks.count.formatted()))")
            } footer: {
                Text(
                    "Tap Edit to select songs. Removing them deletes only the app's copies and their saved references.")
            }
        }
        .navigationTitle("Library Storage")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton().disabled(request.tracks.isEmpty || request.cleaning)
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Remove Selected (\(selection.count))…", role: .destructive) {
                    pendingRemoval = selection
                    confirmingRemoval = true
                }
                .disabled(selection.isEmpty || request.cleaning)
            }
        }
        .confirmationDialog(
            "Remove selected songs?", isPresented: $confirmingRemoval, titleVisibility: .visible
        ) {
            Button("Remove \(pendingRemoval.count) \(pendingRemoval.count == 1 ? "Song" : "Songs")", role: .destructive)
            {
                let ids = pendingRemoval
                Task {
                    if await library.removeTracks(ids) { selection.subtract(ids) }
                }
            }
        } message: {
            Text(
                "This removes the app's copies and saved playlist, queue, favorite and history references for the selected songs. Original source files in Files are not affected."
            )
        }
        .task(id: request) {
            // The size scan reads a value snapshot off the main actor and ignores stale results.
            completedScan = nil
            selection.formIntersection(request.tracks.lazy.map(\.id))
            guard !request.cleaning else { return }
            do {
                let measured = try await library.storageUsage(for: request.tracks)
                try Task.checkCancellation()
                completedScan = (request, measured)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { completedScan = (request, nil) }
            }
        }
    }

    private func trackRow(_ track: Track, bytes: Int64?, checking: Bool) -> some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(bytes.map(size) ?? (checking ? "Checking…" : "Unavailable"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
