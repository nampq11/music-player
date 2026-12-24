import AVKit
import Foundation
import PlayerCore
import SwiftUI

struct NowPlayingView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let track = playback.currentTrack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            CoverArt(url: library.artworkURL(for: track))
                                .aspectRatio(1, contentMode: .fit)
                                .frame(maxWidth: 340)
                                .frame(maxWidth: .infinity)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title).font(.title2.bold())
                                Text(track.artist).font(.title3).foregroundStyle(.secondary)
                            }
                            SeekControl().id(track.id)
                            transport
                            HStack {
                                RoutePicker().frame(width: 44, height: 44)
                                Spacer()
                                SleepTimerMenu()
                                Spacer()
                                NavigationLink {
                                    PlaybackQueueView()
                                } label: {
                                    Label("Queue", systemImage: "list.bullet")
                                }
                            }
                            .font(.subheadline)
                            Divider()
                            NavigationLink {
                                AudioInformationView()
                            } label: {
                                Label("Audio Information", systemImage: "waveform")
                            }
                            .font(.subheadline)
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical)
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    ContentUnavailableView("Nothing playing", systemImage: "music.note")
                }
            }
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if let track = playback.currentTrack {
                        let saved = library.favoriteIDs.contains(track.id)
                        Button {
                            library.toggleFavorite(track.id)
                        } label: {
                            Image(systemName: saved ? "heart.fill" : "heart")
                        }
                        .accessibilityLabel(saved ? "Remove from Favorites" : "Add to Favorites")
                    }
                }
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button(action: playback.toggleShuffle) {
                Image(systemName: "shuffle").frame(width: 44, height: 48)
            }
            .foregroundStyle(playback.queue.isShuffled ? Color.accentColor : Color.secondary)
            .accessibilityLabel("Shuffle")
            .accessibilityValue(playback.queue.isShuffled ? "On" : "Off")
            Spacer(minLength: 0)
            Button(action: playback.previous) {
                Image(systemName: "backward.end.fill").font(.title2).frame(width: 44, height: 48)
            }
            .accessibilityLabel("Previous song or restart")
            Spacer(minLength: 0)
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: 64, height: 64)
                    .foregroundStyle(.background)
                    .background(.primary, in: Circle())
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            Spacer(minLength: 0)
            Button(action: playback.next) {
                Image(systemName: "forward.end.fill").font(.title2).frame(width: 44, height: 48)
            }
            .disabled(!playback.queue.hasNext)
            .accessibilityLabel("Next song")
            Spacer(minLength: 0)
            Button(action: playback.cycleRepeatMode) {
                Image(systemName: playback.queue.repeatMode == .one ? "repeat.1" : "repeat")
                    .frame(width: 44, height: 48)
            }
            .foregroundStyle(playback.queue.repeatMode == .off ? Color.secondary : Color.accentColor)
            .accessibilityLabel("Repeat")
            .accessibilityValue(repeatLabel)
        }
        .buttonStyle(.plain)
    }

    private var repeatLabel: String {
        switch playback.queue.repeatMode {
        case .off: "Off"
        case .all: "Queue"
        case .one: "One song"
        }
    }
}

private struct SeekControl: View {
    @Environment(PlaybackService.self) private var playback
    @State private var pending: Double?
    @State private var dragging = false

    var body: some View {
        let end = playback.duration
        let value = min(max(0, pending ?? playback.position), end)
        VStack(spacing: 3) {
            Slider(
                value: Binding(
                    get: { value },
                    set: { seconds in
                        if dragging { pending = seconds } else { playback.seek(to: seconds) }
                    }), in: 0...(end > 0 ? end : 1),
                onEditingChanged: { editing in
                    dragging = editing
                    if !editing, let pending {
                        playback.seek(to: pending)
                        self.pending = nil
                    }
                }
            )
            .disabled(end <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(timeString(value)) of \(timeString(end))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: playback.seek(to: min(end, value + 10))
                case .decrement: playback.seek(to: max(0, value - 10))
                @unknown default: break
                }
            }
            HStack {
                Text(timeString(value))
                Spacer()
                Text(timeString(end))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .label
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
