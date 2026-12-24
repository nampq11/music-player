import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var library: LibraryStore
    @Bindable var playback: PlaybackService

    @State private var showingImporter = false
    @State private var showingPlayer = false
    @State private var query = ""
    @State private var showingError = false

    private var visibleTracks: [Track] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return library.tracks
        }
        return library.tracks.filter {
            [$0.title, $0.artist, $0.album].contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private var errorMessage: String? {
        library.errorMessage ?? playback.errorMessage
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "music.note.list")
                    } description: {
                        Text("Import audio files from Files to listen offline.")
                    } actions: {
                        Button("Import music") { showingImporter = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(library.isImporting)
                    }
                } else if visibleTracks.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List(visibleTracks) { track in
                        Button {
                            playback.select(track, from: visibleTracks) { library.fileURL(for: $0) }
                        } label: {
                            trackRow(track)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Songs, artists, albums")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Import music", systemImage: "plus")
                    }
                    .disabled(library.isImporting)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if library.isImporting {
                    ProgressView("Importing music…")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(.regularMaterial)
                }
                if playback.currentTrack != nil {
                    miniPlayer
                }
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await library.importFiles(urls) }
            case .failure(let error):
                library.errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $showingPlayer) {
            NowPlayingView(playback: playback)
        }
        .onChange(of: errorMessage, initial: true) { _, message in
            showingError = message != nil
        }
        .alert("Music Player", isPresented: $showingError) {
            Button("OK", role: .cancel) {
                library.errorMessage = nil
                playback.errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? "An unexpected error occurred.")
        }
    }

    private func trackRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            Image(systemName: playback.currentTrack?.id == track.id ? "waveform" : "music.note")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(.quaternary, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).font(.body).lineLimit(1)
                Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(track.format).font(.caption2).fontWeight(.semibold)
                Text(timeString(track.duration)).font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private var miniPlayer: some View {
        HStack(spacing: 12) {
            Button {
                showingPlayer = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(playback.currentTrack?.title ?? "Not playing")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(playback.currentTrack?.artist ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                playback.toggle()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            Button {
                playback.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next track")
            .disabled(!playback.queue.hasNext)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }
}

func timeString(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
    let full = Int(seconds)
    return String(format: "%d:%02d", full / 60, full % 60)
}
