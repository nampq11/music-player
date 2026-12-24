import AVFoundation
import Foundation
import MediaPlayer
import Observation
import PlayerCore

@MainActor
@Observable
final class PlaybackService {
    private(set) var queue = PlaybackQueue()
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var outputSampleRate: Double?
    var errorMessage: String?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var playerObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var resolveURL: (@MainActor (Track) -> URL?)?
    @ObservationIgnored private var playbackID = UUID()
    @ObservationIgnored private var resumeAfterInterruption = false

    var currentTrack: Track? { queue.current }
    var duration: Double { currentTrack?.duration ?? 0 }

    init() {
        observePlayer()
        configureRemoteCommands()
        observeAudioSession()
    }

    func select(_ track: Track, from tracks: [Track], resolveURL: @escaping @MainActor (Track) -> URL?) {
        self.resolveURL = resolveURL
        guard let selected = queue.replace(with: tracks, startingAt: track.id) else { return }
        load(selected)
    }

    func play() {
        guard player.currentItem != nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            outputSampleRate = session.sampleRate
            if duration > 0 && position >= duration - 0.05 {
                seek(to: 0)
            }
            player.play()
        } catch {
            errorMessage = "Audio output unavailable: \(error.localizedDescription)"
        }
    }

    func pause() {
        resumeAfterInterruption = false
        player.pause()
        isPlaying = false
        publishNowPlaying()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func toggle() {
        if isPlaying || player.rate != 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            pause()
        } else {
            play()
        }
    }

    func seek(to seconds: Double) {
        guard player.currentItem != nil, seconds.isFinite else { return }
        let target = max(0, min(seconds, duration))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        position = target
        publishNowPlaying()
    }

    func next() {
        guard let track = queue.next() else { return }
        load(track)
    }

    func previous() {
        if position > 3 {
            seek(to: 0)
        } else if let track = queue.previous() {
            load(track)
        } else {
            seek(to: 0)
        }
    }

    private func load(_ track: Track) {
        playbackID = UUID()
        let id = playbackID
        player.pause()
        isPlaying = false
        position = 0
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        itemObservation?.invalidate()
        itemObservation = nil
        player.replaceCurrentItem(with: nil)

        guard let url = resolveURL?(track), FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "The audio file is missing."
            publishNowPlaying()
            return
        }

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.playbackID == id,
                      let item = self.player.currentItem, item.status == .failed else { return }
                self.errorMessage = item.error?.localizedDescription ?? "Playback failed."
                self.pause()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.playbackID == id else { return }
                if self.queue.hasNext {
                    self.next()
                } else {
                    self.position = self.duration
                    self.pause()
                }
            }
        }
        publishNowPlaying()
        play()
    }

    private func observePlayer() {
        playerObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPlaying = self.player.timeControlStatus == .playing
                self.publishNowPlaying()
            }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let seconds = self.player.currentTime().seconds
                if seconds.isFinite {
                    self.position = max(0, min(seconds, self.duration))
                }
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand) { $0.play() }
        register(center.pauseCommand) { $0.pause() }
        register(center.togglePlayPauseCommand) { $0.toggle() }
        register(center.nextTrackCommand) { $0.next() }
        register(center.previousTrackCommand) { $0.previous() }
        let target = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let seconds = event.positionTime
            Task { @MainActor [weak self] in self?.seek(to: seconds) }
            return .success
        }
        commandTargets.append((center.changePlaybackPositionCommand, target))
        publishNowPlaying()
    }

    private func register(_ command: MPRemoteCommand,
                          action: @escaping @MainActor @Sendable (PlaybackService) -> Void) {
        let target = command.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { action(self) }
            }
            return .success
        }
        commandTargets.append((command, target))
    }

    private func publishNowPlaying() {
        let center = MPRemoteCommandCenter.shared()
        let available = currentTrack != nil && player.currentItem != nil
        center.playCommand.isEnabled = available
        center.pauseCommand.isEnabled = available
        center.togglePlayPauseCommand.isEnabled = available
        center.changePlaybackPositionCommand.isEnabled = available
        center.nextTrackCommand.isEnabled = available && queue.hasNext
        center.previousTrackCommand.isEnabled = available

        guard available, let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
    }

    private func observeAudioSession() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    self.resumeAfterInterruption = self.isPlaying || self.player.rate != 0
                    self.player.pause()
                    self.isPlaying = false
                    self.publishNowPlaying()
                } else if type == AVAudioSession.InterruptionType.ended.rawValue {
                    let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                    let resume = self.resumeAfterInterruption && shouldResume
                    self.resumeAfterInterruption = false
                    if resume { self.play() }
                }
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                guard let self else { return }
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self.pause()
                }
                self.outputSampleRate = AVAudioSession.sharedInstance().sampleRate
            }
        }
    }
}
