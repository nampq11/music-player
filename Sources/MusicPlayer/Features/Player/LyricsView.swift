import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LyricsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.scenePhase) private var scenePhase

    @State private var loaded: (selection: Selection, content: LocalLyrics)?
    @State private var revision = UUID()
    @State private var pickerTrack: UUID?
    @State private var showingPicker = false
    @State private var importing = false
    @State private var removingTrack: Track?

    private struct Selection: Equatable {
        let id: UUID
        let revision: UUID
    }

    private struct Request: Equatable {
        let selection: Selection?
        let active: Bool
    }

    private var currentRequest: Request {
        Request(
            selection: playback.currentTrack.map { Selection(id: $0.id, revision: revision) },
            active: scenePhase == .active)
    }

    var body: some View {
        let track = playback.currentTrack
        let request = currentRequest
        let occurrence = playback.queue.currentEntryID
        let content = loaded?.selection == request.selection ? loaded?.content : nil
        Group {
            if let track {
                VStack(spacing: 0) {
                    VStack(spacing: 3) {
                        Text(verbatim: track.title).font(.headline)
                        Text(verbatim: track.artist).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding()
                    .accessibilityElement(children: .combine)
                    if let content {
                        presentation(content, request: request, occurrence: occurrence)
                            .id(track.id)
                    } else {
                        ProgressView("Reading local lyrics…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    playbackControls
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "music.note")
            }
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let track {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(
                            content?.hasImportedFile == true ? "Replace Lyrics File…" : "Import Lyrics File…",
                            systemImage: "doc.badge.plus"
                        ) {
                            pickerTrack = track.id
                            showingPicker = true
                        }
                        if content?.hasImportedFile == true {
                            Button("Remove Imported Lyrics…", systemImage: "trash", role: .destructive) {
                                removingTrack = track
                            }
                        }
                    } label: {
                        Label("Lyrics options", systemImage: "ellipsis")
                    }
                    .disabled(importing || content == nil)
                }
            }
        }
        .task(id: request) {
            // A protected sidecar may not be readable while the phone is locked.
            // Do not retain a transient failure as the song advances in the background.
            guard request.active, let selection = request.selection else {
                loaded = nil
                return
            }
            let value = await library.lyrics(for: selection.id)
            guard !Task.isCancelled, currentRequest == request else { return }
            loaded = (selection, value)
        }
        .fileImporter(
            isPresented: $showingPicker,
            allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        ) { result in
            guard let target = pickerTrack else { return }
            pickerTrack = nil
            importFile(result, for: target)
        }
        .confirmationDialog(
            "Remove Imported Lyrics?",
            isPresented: Binding(get: { removingTrack != nil }, set: { if !$0 { removingTrack = nil } }),
            titleVisibility: .visible, presenting: removingTrack
        ) { target in
            Button("Remove Lyrics File", role: .destructive) {
                do {
                    try library.removeImportedLyrics(for: target.id)
                    revision = UUID()
                } catch {
                    library.errorMessage = error.localizedDescription
                }
            }
        } message: { target in
            Text(
                verbatim:
                    "The app’s lyric copy for “\(target.title)” will be removed. Embedded lyrics and the original files in Files will stay unchanged."
            )
        }
    }

    @ViewBuilder
    private func presentation(_ content: LocalLyrics, request: Request, occurrence: UUID?) -> some View {
        switch content {
        case .imported(let document), .embedded(let document):
            VStack(spacing: 0) {
                Text(content.hasImportedFile ? "Imported lyric file" : "Embedded in this audio file")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 8)
                LyricsTextView(document: document) { seconds in
                    // The user may tap as the queue advances or a lyric file is replaced.
                    guard request.active, currentRequest == request, let occurrence,
                        playback.queue.currentEntryID == occurrence
                    else { return }
                    playback.seek(to: seconds)
                }
            }
        case .unavailable:
            ContentUnavailableView(
                "No lyrics available", systemImage: "quote.bubble",
                description: Text("Import a local .lrc file you’re authorized to use. Lyrics are never fetched online.")
            )
        case .invalidFile(let message):
            ContentUnavailableView(
                "Lyrics file unavailable", systemImage: "exclamationmark.triangle",
                description: Text("\(message) Replace or remove the imported lyric file from Lyrics options."))
        case .unreadable(let message):
            ContentUnavailableView(
                "Embedded lyrics unavailable", systemImage: "quote.bubble",
                description: Text("\(message) You can still import a local .lrc file."))
        }
    }

    private var playbackControls: some View {
        VStack(spacing: 4) {
            Divider()
            if importing { ProgressView("Importing lyrics…") }
            HStack(spacing: 12) {
                Button(action: playback.toggle) {
                    Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
                SeekControl().id(playback.queue.currentEntryID)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .background(.bar)
    }

    private func importFile(_ result: Result<URL, Error>, for id: UUID) {
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                try await library.importLyrics(result.get(), for: id)
                revision = UUID()
            } catch {
                let failure = error as NSError
                if failure.domain != NSCocoaErrorDomain || failure.code != CocoaError.userCancelled.rawValue {
                    library.errorMessage = error.localizedDescription
                }
            }
        }
    }
}

private struct LyricsTextView: View {
    let document: LyricsDocument
    let seek: (Double) -> Void
    @Environment(PlaybackService.self) private var playback
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var followsPlayback = true

    var body: some View {
        if document.timedLines.isEmpty {
            ScrollView {
                Text(verbatim: document.untimedLines.joined(separator: "\n"))
                    .font(.title3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        } else {
            timedText
        }
    }

    @ViewBuilder
    private func timedRow(_ line: LyricsDocument.TimedLine, highlighted: Bool) -> some View {
        let label = Text(verbatim: line.text)
            .font(.title3)
            .fontWeight(highlighted ? .semibold : .regular)
            .foregroundStyle(highlighted ? Color.primary : Color.secondary)
        if let position = line.seekPosition(in: playback.duration) {
            Button {
                seek(position)
            } label: {
                label
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!playback.hasPlayableItem)
            .accessibilityAddTraits(highlighted ? .isSelected : [])
            .accessibilityHint("Seek to \(position.formatted(.number.precision(.fractionLength(0...3)))) seconds.")
        } else {
            label
                .accessibilityAddTraits(highlighted ? .isSelected : [])
                .accessibilityHidden(!line.hasDisplayText)
        }
    }

    private var timedText: some View {
        let active = document.activeRange(at: playback.position)
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                Toggle("Follow Playback", isOn: $followsPlayback)
                    .padding(.horizontal)
                Text("Tap a timed line to seek.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(document.timedLines.indices, id: \.self) { index in
                            let line = document.timedLines[index]
                            let highlighted = active?.contains(index) == true && line.hasDisplayText
                            timedRow(line, highlighted: highlighted)
                                .id(index)
                        }
                        if !document.untimedLines.isEmpty {
                            Text("Untimed lines").font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                            Text(verbatim: document.untimedLines.joined(separator: "\n"))
                                .font(.title3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            }
            .onChange(of: voiceOver, initial: true) { _, enabled in
                if enabled { followsPlayback = false }
            }
            .onChange(of: active, initial: true) { _, range in
                if followsPlayback, let range { proxy.scrollTo(range.lowerBound, anchor: .center) }
            }
            .onChange(of: followsPlayback) { _, following in
                if following, let active { proxy.scrollTo(active.lowerBound, anchor: .center) }
            }
        }
    }
}
