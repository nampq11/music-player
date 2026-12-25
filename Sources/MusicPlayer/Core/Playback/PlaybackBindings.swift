import AVFoundation
import Foundation
import MediaPlayer
import PlayerCore
import UIKit

/// Owns system registrations as a group. Only primitive event values cross into the main actor.
final class PlaybackBindings {
    private var player: AVPlayer?
    private var clock: Any?
    private var transport: NSKeyValueObservation?
    private var status: NSKeyValueObservation?
    private var sessionNotifications: [NSObjectProtocol] = []
    private var itemNotifications: [NSObjectProtocol] = []
    private var commands: [(MPRemoteCommand, Any)] = []

    private let artworkLoader: NowPlayingArtwork
    @MainActor private var artworkURL: (@MainActor (Track) -> URL?)?
    @MainActor private var artwork: MPMediaItemArtwork?

    @MainActor
    init() { artworkLoader = NowPlayingArtwork() }

    @MainActor
    func connect(_ service: PlaybackService, player: AVPlayer, artworkURL: @escaping @MainActor (Track) -> URL?) {
        self.artworkURL = artworkURL
        self.player = player
        transport = player.observe(\.timeControlStatus, options: [.new, .initial]) { @Sendable [weak service] _, _ in
            Task { @MainActor [weak service] in service?.transportChanged() }
        }
        clock = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { @Sendable [weak service] _ in
            MainActor.assumeIsolated { service?.updatePosition() }
        }

        let notifications = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        sessionNotifications = [
            notifications.addObserver(
                forName: AVAudioSession.interruptionNotification, object: session,
                queue: .main
            ) { @Sendable [weak service] note in
                guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
                let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                MainActor.assumeIsolated {
                    if type == AVAudioSession.InterruptionType.began.rawValue {
                        service?.interruptionBegan()
                    } else if type == AVAudioSession.InterruptionType.ended.rawValue {
                        service?.interruptionEnded(
                            shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                        )
                    }
                }
            },
            notifications.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: session,
                queue: .main
            ) { @Sendable [weak service] note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                MainActor.assumeIsolated { service?.routeChanged(reason) }
            },
        ]

        let center = MPRemoteCommandCenter.shared()
        register(center.playCommand, service) { $0.play() }
        register(center.pauseCommand, service) { $0.pause() }
        register(center.togglePlayPauseCommand, service) { $0.toggle() }
        register(center.nextTrackCommand, service) { $0.next() }
        register(center.previousTrackCommand, service) { $0.previous() }
        let seek = center.changePlaybackPositionCommand.addTarget { @Sendable [weak service] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent, service != nil,
                event.positionTime.isFinite
            else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor [weak service] in service?.seek(to: target) }
            return .success
        }
        commands.append((center.changePlaybackPositionCommand, seek))
        publish(service)
    }

    @MainActor
    private func register(
        _ command: MPRemoteCommand, _ service: PlaybackService,
        _ action: @escaping @MainActor @Sendable (PlaybackService) -> Void
    ) {
        let target = command.addTarget { @Sendable [weak service] _ in
            guard let service else { return .noActionableNowPlayingItem }
            Task { @MainActor in action(service) }
            return .success
        }
        commands.append((command, target))
    }

    @MainActor
    func connectItem(_ item: AVPlayerItem, id: UUID, service: PlaybackService) {
        status = item.observe(\.status, options: [.new, .initial]) { @Sendable [weak service] _, _ in
            Task { @MainActor [weak service] in service?.itemStatusChanged(id) }
        }
        let notifications = NotificationCenter.default
        itemNotifications = [
            notifications.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
                queue: .main
            ) { @Sendable [weak service] _ in
                MainActor.assumeIsolated { service?.reachedEnd(id) }
            },
            notifications.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item,
                queue: .main
            ) { @Sendable [weak service] _ in
                MainActor.assumeIsolated { service?.playbackFailed(id) }
            },
        ]
    }

    func disconnectItem() {
        status?.invalidate()
        status = nil
        for observer in itemNotifications { NotificationCenter.default.removeObserver(observer) }
        itemNotifications.removeAll()
    }

    @MainActor
    func publish(_ service: PlaybackService) {
        let center = MPRemoteCommandCenter.shared()
        let available = service.hasPlayableItem
        center.playCommand.isEnabled = available
        center.pauseCommand.isEnabled = available
        center.togglePlayPauseCommand.isEnabled = available
        center.changePlaybackPositionCommand.isEnabled = available
        center.nextTrackCommand.isEnabled = available && service.queue.hasNext
        center.previousTrackCommand.isEnabled = available
        let track = available ? service.currentTrack : nil
        artworkLoader.select(track.flatMap { artworkURL?($0) }) { [weak self, weak service] image in
            guard let self else { return }
            artwork = image.map(Self.systemArtwork)
            if image != nil, let service { publish(service) }
        }
        guard let track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: service.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: service.position,
            MPNowPlayingInfoPropertyPlaybackRate: service.isPlaying ? 1.0 : 0.0,
        ]
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private static func systemArtwork(_ bitmap: CGImage) -> MPMediaItemArtwork {
        let image = UIImage(cgImage: bitmap)
        let bounds = image.size
        return MPMediaItemArtwork(boundsSize: bounds) { @Sendable size in
            let factor = min(size.width / bounds.width, size.height / bounds.height)
            guard factor > 0, factor < 1 else { return image }
            let target = CGSize(width: bounds.width * factor, height: bounds.height * factor)
            return image.preparingThumbnail(of: target) ?? image
        }
    }

    deinit {
        disconnectItem()
        transport?.invalidate()
        if let clock { player?.removeTimeObserver(clock) }
        for observer in sessionNotifications { NotificationCenter.default.removeObserver(observer) }
        for (command, target) in commands { command.removeTarget(target) }
    }
}
