import AVFoundation
import Foundation
import Observation
import PlayerCore

@MainActor
@Observable
final class PlaybackService {
    private(set) var queue = PlaybackQueue()
    private(set) var isPlaying = false
    private(set) var playbackRequested = false
    private(set) var position: Double = 0
    private(set) var outputSampleRate: Double?
    private(set) var sleepDeadline: Date?
    var errorMessage: String?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let bindings = PlaybackBindings()
    @ObservationIgnored private var resolveURL: (@MainActor (Track) -> URL?)?
    @ObservationIgnored private var onFirstPlay: (@MainActor (UUID) -> Void)?
    @ObservationIgnored private var checkpointURL: URL?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var lastSave = ContinuousClock.now
    @ObservationIgnored private var itemID = UUID()
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var seekID: UUID?
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var sleepTask: Task<Void, Never>?

    var currentTrack: Track? { queue.current }
    var duration: Double { currentTrack?.duration ?? 0 }
    var hasPlayableItem: Bool { player.currentItem != nil && player.currentItem?.status != .failed }

    func attach(tracks: [Track], resolveURL: @escaping @MainActor (Track) -> URL?,
                onFirstPlay: @escaping @MainActor (UUID) -> Void) {
        guard self.resolveURL == nil else { return }
        self.resolveURL = resolveURL
        self.onFirstPlay = onFirstPlay
        bindings.connect(self, player: player)

        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
                .appendingPathComponent("MusicPlayer", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("playback.json")
            do {
                let data = try Data(contentsOf: url)
                let saved = try JSONDecoder().decode(PlaybackBookmark.self, from: data).restore(using: tracks)
                queue = saved.queue
                loadCurrent(playing: false, at: saved.position)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // First launch: there is no playback state to restore.
            }
            checkpointURL = url
        } catch {
            // Do not overwrite a corrupt or temporarily unreadable checkpoint.
            errorMessage = "Playback state could not be opened. You can still play your library."
        }
    }

    func select(_ track: Track, from tracks: [Track]) {
        guard tracks.contains(where: { $0.id == track.id }) else { return }
        queue.replace(with: tracks, startingAt: track.id)
        loadCurrent(playing: true)
        checkpointChange()
    }

    func selectEntry(_ id: UUID) {
        guard queue.selectEntry(id) != nil else { return }
        loadCurrent(playing: true)
        checkpointChange()
    }

    func enqueue(_ track: Track) {
        let wasEmpty = queue.entries.isEmpty
        queue.enqueue(track)
        if wasEmpty { loadCurrent(playing: false) }
        checkpointChange()
    }

    func removeEntry(_ id: UUID) {
        let old = queue.currentEntryID
        queue.removeEntry(id)
        if old != queue.currentEntryID { loadCurrent(playing: playbackRequested) }
        checkpointChange()
    }

    func moveQueue(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: offsets, toOffset: destination)
        checkpointChange()
    }

    func toggleShuffle() {
        queue.toggleShuffle()
        checkpointChange()
    }

    func cycleRepeatMode() {
        queue.cycleRepeatMode()
        checkpointChange()
    }

    func reconcile(with tracks: [Track]) {
        let old = queue.currentEntryID
        let entries = queue.entries
        queue.reconcile(with: tracks)
        guard queue.entries != entries else { return }
        if old != queue.currentEntryID { loadCurrent(playing: playbackRequested) }
        checkpointChange()
    }

    func next() {
        guard queue.next() != nil else { return }
        loadCurrent(playing: playbackRequested)
        checkpointChange()
    }

    func previous() {
        if position > 3 || queue.previous() == nil {
            seek(to: 0)
        } else {
            loadCurrent(playing: playbackRequested)
            checkpointChange()
        }
    }

    func play() {
        guard currentTrack != nil, !interrupted else { return }
        if !hasPlayableItem {
            loadCurrent(playing: true, at: position)
            return
        }
        playbackRequested = true
        if duration > 0, position >= duration {
            recorded = false
            seek(to: 0)
        } else {
            applyIntentWhenReady()
        }
    }

    func pause() {
        playbackRequested = false
        player.pause()
        isPlaying = false
        deactivateSession()
        bindings.publish(self)
        saveState()
    }

    func toggle() {
        if playbackRequested { pause() } else { play() }
    }

    func seek(to seconds: Double) {
        guard hasPlayableItem, seconds.isFinite else { return }
        position = max(0, min(seconds, duration))
        pendingSeek = position
        seekID = nil
        applyIntentWhenReady()
        checkpointChange()
    }

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDeadline = nil
        guard let minutes, (1...1440).contains(minutes) else { return }
        let seconds = minutes * 60
        sleepDeadline = Date().addingTimeInterval(Double(seconds))
        sleepTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.sleepDeadline = nil
            self.pause()
        }
    }

    func saveState() {
        guard dirty, let checkpointURL else { return }
        lastSave = .now
        do {
            let bookmark = PlaybackBookmark(queue: queue, position: position)
            try JSONEncoder().encode(bookmark).write(to: checkpointURL, options: .atomic)
            dirty = false
        } catch {
            errorMessage = "Playback position could not be saved. Check available storage."
        }
    }

    private func checkpointChange() {
        dirty = true
        saveState()
        bindings.publish(self)
    }

    private func loadCurrent(playing: Bool, at start: Double = 0) {
        itemID = UUID()
        bindings.disconnectItem()
        player.pause()
        player.replaceCurrentItem(with: nil)
        seekID = nil
        recorded = false
        isPlaying = false
        playbackRequested = playing && !interrupted
        position = min(max(0, start), duration)
        pendingSeek = position > 0 ? position : nil
        guard let track = currentTrack else {
            pause()
            return
        }
        guard let url = resolveURL?(track), url.isFileURL,
              FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "The audio file is missing. Remove the track and import it again."
            pause()
            return
        }
        if !playbackRequested { deactivateSession() }
        let item = AVPlayerItem(asset: LocalAudioAsset.open(url))
        player.replaceCurrentItem(with: item)
        bindings.connectItem(item, id: itemID, service: self)
        bindings.publish(self)
    }

    func itemStatusChanged(_ id: UUID) {
        guard itemID == id, let item = player.currentItem else { return }
        if item.status == .failed {
            playbackFailed(id)
        } else if item.status == .readyToPlay {
            applyIntentWhenReady()
        }
    }

    func playbackFailed(_ id: UUID) {
        guard itemID == id else { return }
        errorMessage = "The audio could not be played. Try another track or import the file again."
        pause()
    }

    private func applyIntentWhenReady() {
        guard player.currentItem?.status == .readyToPlay, seekID == nil else { return }
        if let target = pendingSeek {
            let ticket = UUID()
            seekID = ticket
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self, self.seekID == ticket else { return }
                    self.seekID = nil
                    self.pendingSeek = nil
                    self.updatePosition()
                    guard finished else {
                        self.errorMessage = "The playback position could not be reached. Try seeking again."
                        self.pause()
                        return
                    }
                    self.applyIntentWhenReady()
                    self.bindings.publish(self)
                }
            }
            return
        }
        guard playbackRequested, !interrupted else { return }
        do {
            if !sessionActive {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                sessionActive = true
                outputSampleRate = session.sampleRate > 0 ? session.sampleRate : nil
            }
            player.play()
        } catch {
            errorMessage = "Audio output is unavailable. Check the current output and try again."
            pause()
        }
    }

    func transportChanged() {
        isPlaying = playbackRequested && player.timeControlStatus == .playing
        if isPlaying, !recorded, let track = currentTrack {
            recorded = true
            onFirstPlay?(track.id)
        }
        bindings.publish(self)
    }

    func updatePosition() {
        guard pendingSeek == nil, player.currentItem != nil else { return }
        let seconds = player.currentTime().seconds
        if seconds.isFinite {
            let updated = max(0, min(seconds, duration))
            if updated != position {
                position = updated
                dirty = true
            }
        }
        if isPlaying, lastSave.duration(to: .now) >= .seconds(15) { saveState() }
    }

    func reachedEnd(_ id: UUID) {
        guard itemID == id, playbackRequested, pendingSeek == nil else { return }
        // Ignore an end notification queued before a seek back into the same item.
        let end = player.currentItem?.duration.seconds ?? .nan
        let now = player.currentTime().seconds
        if end.isFinite, now.isFinite, now + 0.5 < end { return }
        if queue.advanceAfterEnd() != nil {
            loadCurrent(playing: true)
            checkpointChange()
        } else {
            position = duration
            dirty = true
            pause()
        }
    }

    func interruptionBegan() {
        interrupted = true
        player.pause()
        sessionActive = false
        outputSampleRate = nil
        isPlaying = false
        bindings.publish(self)
        saveState()
    }

    func interruptionEnded(shouldResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        if shouldResume && playbackRequested { play() } else { pause() }
    }

    func routeChanged(_ reason: UInt?) {
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            // Do not suddenly expose private headphone playback through the speaker.
            pause()
        } else if sessionActive {
            let rate = AVAudioSession.sharedInstance().sampleRate
            outputSampleRate = rate > 0 ? rate : nil
        }
    }

    private func deactivateSession() {
        guard sessionActive else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionActive = false
        outputSampleRate = nil
    }
}
