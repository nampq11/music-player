import Foundation
import PlayerCore
import SwiftUI

struct AudioInformationView: View {
    let trackID: UUID?
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    init(trackID: UUID? = nil) {
        self.trackID = trackID
    }

    private var selectedTrack: Track? {
        guard let id = trackID ?? playback.currentTrack?.id else { return nil }
        return library.tracks.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let song = selectedTrack {
                List {
                    Section {
                        trackHeader(song)
                            .padding(.vertical, 8)
                            .listRowSeparator(.hidden)
                    }
                    Section("Source File") {
                        LabeledContent("Album", value: song.album)
                        LabeledContent("Container", value: AudioPropertyText.reportedName(song.format))
                        LabeledContent("Codec", value: AudioPropertyText.reportedName(song.codec))
                        LabeledContent("Encoding", value: song.sourceEncoding?.rawValue ?? "Unknown")
                        LabeledContent("Sample rate", value: AudioPropertyText.sampleRate(song.sampleRate))
                        LabeledContent("Channels", value: song.channels.map(String.init) ?? "Unknown")
                        LabeledContent("Bit depth", value: song.bitDepth.map { "\($0) bits" } ?? "Unknown")
                        LabeledContent("Estimated bitrate", value: AudioPropertyText.bitrate(song.estimatedBitrate))
                        LabeledContent("Duration", value: timeString(song.duration))
                        LabeledContent(
                            "File size",
                            value: ByteCountFormatter.string(fromByteCount: song.byteCount, countStyle: .file))
                        LabeledContent(
                            "Storage", value: library.fileURL(for: song) == nil ? "Unavailable" : "On device")
                    }
                    if let current = playback.currentTrack, current.id == song.id {
                        outputSection
                        Section {
                            LabeledContent(
                                "Mode",
                                value: playback.playbackMode == .direct ? "Direct Playback" : "Enhanced Playback")
                            LabeledContent(
                                "ReplayGain",
                                value: AudioPropertyText.replayGain(
                                    mode: playback.playbackMode, selection: playback.replayGainMode,
                                    tags: current.replayGain))
                        } header: {
                            Text("Player Processing")
                        } footer: {
                            Text(
                                "These are settings for this song, not measured output levels. Fermata applies no EQ or crossfade."
                            )
                        }
                    } else {
                        Section("Playback") {
                            Text("This is not the current song. Its output route and player processing are not shown.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.plain)
            } else {
                ContentUnavailableView(
                    trackID == nil ? "No song selected" : "Song unavailable", systemImage: "music.note",
                    description: Text(
                        trackID == nil
                            ? "Select a song to see its audio information."
                            : "This song is no longer in your library."))
            }
        }
        .navigationTitle("Track Info")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func trackHeader(_ song: Track) -> some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            CoverArt(url: library.artworkURL(for: song))
                .frame(width: 80, height: 80)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: song.title).font(.title3.weight(.semibold))
                Text(verbatim: song.artist).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var outputSection: some View {
        Section {
            if let output = playback.activeOutput {
                LabeledContent("Route", value: output.route)
                LabeledContent("Session sample rate", value: AudioPropertyText.sampleRate(output.sampleRate))
                LabeledContent("Output channels", value: output.channels > 0 ? String(output.channels) : "Unknown")
            } else {
                Text("No active playback session. Play this song to see its output route.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Audio Output")
        } footer: {
            Text(
                "iOS reports session settings, not the Bluetooth codec or the DAC’s final bit depth. A lossless file or matching sample rates do not establish bit-perfect output."
            )
        }
    }
}
