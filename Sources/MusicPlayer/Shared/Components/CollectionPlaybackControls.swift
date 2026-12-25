import PlayerCore
import SwiftUI

/// The same native controls start the exact ordering supplied by each browse surface.
struct CollectionPlaybackControls: View {
    let collection: String
    var compact = false
    let tracks: () -> [Track]
    @Environment(PlaybackService.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if compact {
            buttons.buttonStyle(.plain).foregroundStyle(.tint)
        } else {
            buttons.buttonStyle(.bordered)
        }
    }

    private var buttons: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: compact ? 24 : 8))
        return layout {
            Button {
                playback.playCollection(tracks(), shuffled: false)
            } label: {
                Label("Play All", systemImage: "play.fill")
                    .frame(maxWidth: compact ? nil : .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Play All, \(collection)")
            Button {
                playback.playCollection(tracks(), shuffled: true)
            } label: {
                Label("Shuffle All", systemImage: "shuffle")
                    .frame(maxWidth: compact ? nil : .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Shuffle All, \(collection)")
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct QueueActions: View {
    var scope: String? = nil
    let tracks: () -> [Track]
    @Environment(PlaybackService.self) private var playback

    var body: some View {
        Button(scope.map { "Play Next · \($0)" } ?? "Play Next", systemImage: "text.insert") {
            playback.enqueue(tracks(), at: .next)
        }
        Button(scope.map { "Play Last · \($0)" } ?? "Play Last", systemImage: "text.append") {
            playback.enqueue(tracks(), at: .last)
        }
    }
}
