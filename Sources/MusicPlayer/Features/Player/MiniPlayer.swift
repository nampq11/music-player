import PlayerCore
import SwiftUI

struct MiniPlayer: View {
    let track: Track
    let open: () -> Void
    var compact = false

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 8) {
                    if !compact || !typeSize.isAccessibilitySize {
                        CoverArt(url: library.artworkURL(for: track))
                            .frame(width: compact ? 34 : 38, height: compact ? 34 : 38)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.subheadline.weight(.medium))
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        if !compact {
                            Text(track.artist).font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Now Playing, \(track.title), \(track.artist)")
            Button(action: playback.toggle) {
                Image(systemName: playback.playbackRequested ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(playback.playbackRequested ? "Pause" : "Play")
            if !compact && !typeSize.isAccessibilitySize {
                Button(action: playback.next) {
                    Image(systemName: "forward.end.fill")
                        .foregroundStyle(playback.queue.hasNext ? Color.primary : Color.secondary)
                        .frame(width: 44, height: 44)
                }
                .disabled(!playback.queue.hasNext)
                .accessibilityLabel("Next song")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, compact ? 8 : 12)
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) {
            if !compact {
                MiniPlayerProgress()
                    .padding(.horizontal, 12)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct MiniPlayerProgress: View {
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        if playback.duration > 0 {
            ProgressView(value: min(max(0, playback.position), playback.duration), total: playback.duration)
                .progressViewStyle(.linear)
                .scaleEffect(x: 1, y: 0.5, anchor: .bottom)
                .opacity(0.72)
                .accessibilityHidden(true)
        }
    }
}
