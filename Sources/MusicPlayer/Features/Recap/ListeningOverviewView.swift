import Foundation
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct PrivateListeningToggle: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        Toggle(
            "Private Listening",
            isOn: Binding(
                get: { library.privateListening },
                set: { enabled in
                    if enabled { playback.endListeningParticipation() }
                    library.setPrivateListening(enabled)
                }
            )
        )
        .accessibilityHint("Pauses listening history and Recap. Stays on until you turn it off.")
    }
}

struct HistoryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @State private var selected: PlayEvent?

    var body: some View {
        let byID = Dictionary(uniqueKeysWithValues: library.tracks.map { ($0.id, $0) })
        List {
            Section {
                PrivateListeningToggle()
                NavigationLink("Listening Overview & Recap") { ListeningOverviewView() }
            } footer: {
                Text("Keep up to 500 individual starts. Older recorded listening is summarized in Recap.")
            }
            if library.history.isEmpty {
                Text("No retained playback starts.").foregroundStyle(.secondary)
            } else {
                Section("Recorded starts") {
                    ForEach(library.history) { event in
                        if let track = byID[event.trackID] {
                            HStack {
                                SongRow(
                                    track: track, subtitle: event.date.formatted(date: .abbreviated, time: .shortened)
                                ) {
                                    playback.select(track, from: [track])
                                }
                                Button(role: .destructive) {
                                    selected = event
                                } label: {
                                    Image(systemName: "minus.circle").frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove this play of \(track.title) from history")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Playback History")
        .modifier(QueueUndoToolbar())
        .confirmationDialog(
            "Remove this recorded play?",
            isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
            titleVisibility: .visible, presenting: selected
        ) { event in
            Button("Remove This Play", role: .destructive) {
                playback.endListeningParticipation(for: event.id)
                library.removeHistoryEvent(event.id)
            }
        } message: { event in
            Text(
                "Removes the start on \(event.date.formatted()) and its measured listening time. Totals and recents update; audio and queue are unchanged."
            )
        }
    }
}

struct ListeningOverviewView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @State private var period = ListeningPeriod.week
    @State private var previous = false
    @State private var referenceDate = Date()
    @State private var removal: DateInterval?
    @State private var export: ExportedJSONDocument?
    @State private var exporting = false
    @State private var exportError: String?

    var body: some View {
        let report = library.listeningReport(period, at: referenceDate, previous: previous)
        let ranked = report.rankedTracks(in: library.tracks)
        List {
            Section {
                PrivateListeningToggle()
                Picker("Period", selection: $period) {
                    ForEach(ListeningPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if period != .all { Toggle("Previous completed period", isOn: $previous) }
                if let interval = report.interval { Text(Self.periodLabel(interval)).foregroundStyle(.secondary) }
            } footer: {
                Text(
                    "Private Listening lasts across launches. Turning it off records the next new play, never the private portion. Weeks start Monday; periods use UTC."
                )
            }
            if !report.hasPeriodDetail {
                Text(
                    "Daily detail is no longer available for this entire period. Choose a newer period or All time for accurate totals."
                )
            } else if ranked.isEmpty {
                ContentUnavailableView(
                    "No recorded listening", systemImage: "headphones",
                    description: Text(
                        "There are no saved starts or measured audio in this period. Private listening never contributes."
                    ))
            } else {
                Section(previous && period != .all ? "Fermata Recap" : "Listening overview") {
                    LabeledContent("Measured listening", value: Self.duration(report.total))
                    LabeledContent("Recorded starts", value: report.total.plays.formatted())
                    if report.total.unmeasuredPlays > 0 {
                        Text("\(report.total.unmeasuredPlays) earlier starts have no measured duration.").font(
                            .footnote)
                    }
                }
                Section("Top tracks") {
                    ForEach(ranked.prefix(5)) { track in
                        LabeledContent(
                            track.title, value: Self.rankLabel(report.tracks[track.id, default: ListeningTotal()]))
                    }
                    NavigationLink("Open Top Tracks") {
                        List {
                            CollectionPlaybackControls(collection: "Top Tracks") { ranked }
                            SongRows(tracks: ranked)
                        }
                        .navigationTitle("Top Tracks")
                        .modifier(QueueUndoToolbar())
                    }
                }
                let groups = report.groups(in: library.tracks)
                groupRows("Top artists", groups.artists)
                groupRows("Top albums", groups.albums)
                Section {
                    Button("Export This Summary…", systemImage: "square.and.arrow.up") {
                        do {
                            playback.checkpointListening()
                            let current = library.listeningReport(period, at: referenceDate, previous: previous)
                            export = ExportedJSONDocument(bytes: try current.export(library: library.tracks))
                            exporting = true
                        } catch { exportError = error.localizedDescription }
                    }
                    if let interval = report.interval {
                        Button("Remove Listening in This Period…", role: .destructive) { removal = interval }
                    }
                } footer: {
                    Text(
                        "JSON includes song and artist names, counts and measured time, not audio or individual events. Select On My iPhone for a device-local export. A Files provider you select may sync its copy."
                    )
                }
            }
            if let exportError { Text(verbatim: exportError) }
        }
        .navigationTitle("Listening")
        .onAppear {
            referenceDate = Date()
            playback.checkpointListening()
        }
        .fileExporter(
            isPresented: $exporting, document: export, contentType: .json, defaultFilename: "Fermata Listening Summary"
        ) { result in
            export = nil
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                exportError = error.localizedDescription
            }
        }
        .confirmationDialog(
            "Remove this period from listening history?",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible,
            presenting: removal
        ) { interval in
            Button("Remove This Period", role: .destructive) {
                playback.endListeningParticipation()
                library.removeListening(in: interval)
            }
        } message: { interval in
            Text(
                "\(Self.periodLabel(interval)). Removes every start and measured second in these UTC days. The current play will not be re-recorded. Music and the queue stay unchanged."
            )
        }
    }

    private func groupRows(_ title: String, _ rows: [ListeningReport.Group]) -> some View {
        Section(title) {
            ForEach(Array(rows.prefix(5).enumerated()), id: \.offset) { _, row in
                LabeledContent {
                    Text(Self.rankLabel(row.total))
                } label: {
                    Text(verbatim: row.name)
                    if let subtitle = row.subtitle { Text(verbatim: subtitle) }
                }
            }
        }
    }

    private static func periodLabel(_ interval: DateInterval) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "MMM d, yyyy"
        return
            "\(format.string(from: interval.start)) – \(format.string(from: interval.end.addingTimeInterval(-1))) UTC"
    }

    private static func rankLabel(_ value: ListeningTotal) -> String {
        "\(duration(value)) · \(value.plays) \(value.plays == 1 ? "start" : "starts")"
    }

    private static func duration(_ value: ListeningTotal) -> String {
        if value.listenedSeconds == 0, value.unmeasuredPlays > 0, value.unmeasuredPlays == value.plays {
            return "Not measured"
        }
        return Duration.seconds(value.listenedSeconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }
}
