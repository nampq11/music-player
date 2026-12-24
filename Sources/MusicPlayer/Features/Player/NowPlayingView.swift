import Foundation
import SwiftUI

struct NowPlayingView: View {
    @Bindable var playback: PlaybackService
    @Environment(\.dismiss) private var dismiss
    @State private var seekPosition: Double = 0
    @State private var isSeeking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    artwork

                    VStack(alignment: .leading, spacing: 6) {
                        Text(playback.currentTrack?.title ?? "Not playing")
                            .font(.title2.bold())
                        Text(playback.currentTrack?.artist ?? "")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 4) {
                        Slider(value: Binding(
                            get: { isSeeking ? seekPosition : playback.position },
                            set: { seekPosition = $0 }
                        ), in: 0...max(1, playback.duration), onEditingChanged: { editing in
                            if editing {
                                seekPosition = playback.position
                                isSeeking = true
                            } else {
                                isSeeking = false
                                playback.seek(to: seekPosition)
                            }
                        })
                        .accessibilityLabel("Playback position")
                        HStack {
                            Text(timeString(isSeeking ? seekPosition : playback.position))
                            Spacer()
                            Text(timeString(playback.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 36) {
                        Button { playback.previous() } label: {
                            Image(systemName: "backward.end.fill")
                                .font(.title)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Previous track or restart")
                        Button { playback.toggle() } label: {
                            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                .font(.largeTitle)
                                .frame(width: 72, height: 72)
                                .background(.tint, in: Circle())
                                .foregroundStyle(.background)
                        }
                        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                        Button { playback.next() } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.title)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Next track")
                        .disabled(!playback.queue.hasNext)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)

                    signalInfo
                }
                .padding(24)
            }
            .navigationTitle("Now playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24)
                .fill(LinearGradient(colors: [.indigo.opacity(0.8), .black],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "waveform")
                .font(.system(size: 70, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var signalInfo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Audio information").font(.headline)
            LabeledContent("File format", value: playback.currentTrack?.format ?? "—")
            LabeledContent("Source sample rate", value: rateText(playback.currentTrack?.sampleRate))
            LabeledContent("Audio session rate", value: rateText(playback.outputSampleRate))
            Text("The session rate is not a guarantee of bit-perfect output.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .padding()
        .background(.quaternary, in: .rect(cornerRadius: 16))
    }

    private func rateText(_ rate: Double?) -> String {
        guard let rate, rate.isFinite, rate > 0 else { return "Unknown" }
        return String(format: "%.1f kHz", rate / 1000)
    }
}
