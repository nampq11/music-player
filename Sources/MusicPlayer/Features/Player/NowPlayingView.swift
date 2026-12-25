import AVKit
import Foundation
import PlayerCore
import SwiftUI
import UIKit

struct NowPlayingView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var detail: Detail?

    private var accent: Color { AppAccent.color(for: colorScheme) }

    private enum Detail: Hashable, Identifiable {
        case queue, information, lyrics, sleepTimer
        case credits(UUID)
        case album(AlbumKey)
        case artist(String)
        var id: Self { self }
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
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .navigationTitle(library.privateListening ? "Now Playing · Private" : "Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Close Now Playing")
                }
                if let track = playback.currentTrack {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            let favorite = library.favoriteIDs.contains(track.id)
                            Button(
                                favorite ? "Remove from Favorites" : "Add to Favorites",
                                systemImage: favorite ? "heart.slash" : "heart"
                            ) {
                                library.toggleFavorite(track.id)
                            }
                            Button("Go to Album", systemImage: "square.stack") { detail = .album(AlbumKey(track)) }
                            Button("Go to Artist", systemImage: "person") { detail = .artist(track.artist) }
                            Button("Lyrics", systemImage: "quote.bubble") { detail = .lyrics }
                            Button("Audio Information", systemImage: "info.circle") { detail = .information }
                            PrivateListeningToggle()
                            Button("Sleep Timer", systemImage: "moon") { detail = .sleepTimer }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("More playback options")
                    }
                }
            }
        }
        .modifier(PlayerErrorAlert(enabled: detail == nil))
        .sheet(item: $detail) { detail in
            NavigationStack {
                Group {
                    switch detail {
                    case .queue: PlaybackQueueView()
                    case .information: AudioInformationView()
                    case .credits(let id): TrackDetailsView(trackID: id)
                    case .lyrics: LyricsView()
                    case .sleepTimer: SleepTimerView()
                    case .album(let key): SongCollection(kind: .album(key))
                    case .artist(let name): SongCollection(kind: .artist(name))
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
        GeometryReader { geometry in
            let coverSide = min(320, max(0, geometry.size.width - 54), max(140, geometry.size.height * 0.48))
            ScrollView {
                VStack(spacing: 16) {
                    CoverArt(url: library.artworkURL(for: track))
                        .frame(width: coverSide, height: coverSide)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.10), radius: 12, y: 6)
                    trackHeader(track)
                    SeekControl().id(playback.queue.currentEntryID)
                    transport
                    tools
                    if playback.sleepTimer != .off {
                        Button {
                            detail = .sleepTimer
                        } label: {
                            Label {
                                SleepTimerStatus(timer: playback.sleepTimer)
                            } icon: {
                                Image(systemName: "moon.fill")
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityHint("Change or turn off the sleep timer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func trackHeader(_ track: Track) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: track.title).font(.title2.weight(.bold))
                Text(verbatim: track.artist).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button {
                detail = .credits(track.id)
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Track details")
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button(action: playback.previous) {
                Image(systemName: "backward.end.fill")
                    .font(.title2).frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Previous song or restart")
            Spacer(minLength: 0)
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: 64, height: 64)
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .background(accent, in: Circle())
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            Spacer(minLength: 0)
            Button(action: playback.next) {
                Image(systemName: "forward.end.fill")
                    .font(.title2).frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .disabled(!playback.queue.hasNext)
            .accessibilityLabel("Next song")
        }
        .frame(maxWidth: 340)
        .buttonStyle(.plain)
        // Keep symbol-only targets separate at accessibility text sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func modeButton(_ title: String, icon: String, value: String, active: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon)
                    .foregroundStyle(active ? accent : Color.secondary)
                    .frame(width: 44, height: 44)
                    .background(active ? accent.opacity(0.13) : Color.clear, in: Circle())
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(active ? .isSelected : [])
        .frame(maxWidth: .infinity)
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
            modeButton(
                "Shuffle", icon: "shuffle", value: playback.queue.isShuffled ? "On" : "Off",
                active: playback.queue.isShuffled, action: playback.toggleShuffle)
            modeButton(
                "Repeat", icon: playback.queue.repeatMode == .one ? "repeat.1" : "repeat",
                value: repeatLabel, active: playback.queue.repeatMode != .off, action: playback.cycleRepeatMode)
            style.label(
                icon: RoutePicker().frame(width: 44, height: 44), title: Text("Output").accessibilityHidden(true)
            )
            .frame(maxWidth: .infinity)
            Button {
                detail = .queue
            } label: {
                Label("Queue", systemImage: "list.bullet")
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Queue")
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
        HStack(spacing: 8) {
            icon.font(.system(size: 20)).frame(minWidth: 44, minHeight: 44)
            if largeText { title.font(.body) }
        }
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
