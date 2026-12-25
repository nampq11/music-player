import AVKit
import Foundation
import PlayerCore
import SwiftUI

struct NowPlayingView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var detail: Detail?

    private enum Detail: Hashable, Identifiable {
        case queue, information, lyrics
        var id: Self { self }
    }

    private var backdrop: Color {
        contrast == .increased ? .black : Color(red: 0.11, green: 0.11, blue: 0.16)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let track = playback.currentTrack {
                    listeningView(for: track)
                } else {
                    ContentUnavailableView("Nothing playing", systemImage: "music.note")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(backdrop.ignoresSafeArea())
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(backdrop, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Close Now Playing")
                }
                if playback.currentTrack != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Lyrics", systemImage: "quote.bubble") { detail = .lyrics }
                            Button {
                                detail = .information
                            } label: {
                                Label("Audio Information", systemImage: "waveform")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("More playback options")
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(AppAccent.dark)
        .presentationBackground(backdrop)
        .modifier(PlayerErrorAlert(enabled: detail == nil))
        // The listening surface is dark; the native detail sheets follow the user's appearance.
        .sheet(item: $detail) { detail in
            NavigationStack {
                Group {
                    switch detail {
                    case .queue: PlaybackQueueView()
                    case .information: AudioInformationView()
                    case .lyrics: LyricsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { self.detail = nil }
                    }
                }
            }
            .presentationDragIndicator(.visible)
            .modifier(PlayerErrorAlert())
        }
    }

    private func listeningView(for track: Track) -> some View {
        GeometryReader { size in
            ScrollView {
                VStack(spacing: 20) {
                    CoverArt(url: library.artworkURL(for: track))
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: min(360, max(140, size.size.height * 0.48)))
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title).font(.title.bold())
                            Text(track.artist).font(.title3).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 0)
                        let saved = library.favoriteIDs.contains(track.id)
                        Button {
                            library.toggleFavorite(track.id)
                        } label: {
                            Image(systemName: saved ? "heart.fill" : "heart")
                                .font(.title3)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(saved ? "Remove from Favorites" : "Add to Favorites")
                    }
                    SeekControl().id(playback.queue.currentEntryID)
                    transport
                    tools
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, minHeight: size.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            modeButton(
                "Shuffle", icon: "shuffle", value: playback.queue.isShuffled ? "On" : "Off",
                active: playback.queue.isShuffled, action: playback.toggleShuffle)
            Spacer(minLength: 0)
            Button(action: playback.previous) {
                Image(systemName: "backward.end.fill").font(.title2).frame(width: 44, height: 48)
            }
            .accessibilityLabel("Previous song or restart")
            Spacer(minLength: 0)
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: 70, height: 70)
                    .foregroundStyle(backdrop)
                    .background(AppAccent.dark, in: Circle())
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            Spacer(minLength: 0)
            Button(action: playback.next) {
                Image(systemName: "forward.end.fill").font(.title2).frame(width: 44, height: 48)
            }
            .disabled(!playback.queue.hasNext)
            .accessibilityLabel("Next song")
            Spacer(minLength: 0)
            modeButton(
                "Repeat", icon: playback.queue.repeatMode == .one ? "repeat.1" : "repeat",
                value: repeatLabel, active: playback.queue.repeatMode != .off, action: playback.cycleRepeatMode)
        }
        .buttonStyle(.plain)
        // These are symbol-only buttons. Keep their targets separate at accessibility text sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func modeButton(_ title: String, icon: String, value: String, active: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(active ? backdrop : .secondary)
                .frame(width: 44, height: 44)
                .background(active ? AppAccent.dark : Color.clear, in: Circle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var repeatLabel: String {
        switch playback.queue.repeatMode {
        case .off: "Off"
        case .all: "Queue"
        case .one: "One song"
        }
    }

    private var tools: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        let style = ListeningToolLabelStyle(largeText: typeSize.isAccessibilitySize)
        return layout {
            style.label(
                icon: RoutePicker().frame(width: 44, height: 44), title: Text("Output").accessibilityHidden(true)
            )
            .frame(maxWidth: .infinity)
            SleepTimerMenu(title: "Timer").frame(maxWidth: .infinity)
            Button {
                detail = .queue
            } label: {
                Label("Queue", systemImage: "list.bullet")
            }
            .frame(maxWidth: .infinity)
        }
        .labelStyle(style)
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}

private struct ListeningToolLabelStyle: LabelStyle {
    let largeText: Bool

    func makeBody(configuration: Configuration) -> some View {
        label(icon: configuration.icon, title: configuration.title)
    }

    func label<Icon: View, Title: View>(icon: Icon, title: Title) -> some View {
        let layout = largeText ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 2))
        return layout {
            icon.font(.title3).frame(minWidth: 44, minHeight: 44)
            title.font(largeText ? .body : .caption)
        }
        .multilineTextAlignment(.center)
        .frame(minWidth: 44)
    }
}

struct SeekControl: View {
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
                Text("−\(timeString(end - value))")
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
