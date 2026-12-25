import AVFoundation
import Foundation
import Observation
import PlayerCore

@MainActor
@Observable
final class PlaybackService {
    private(set) var queue = PlaybackQueue()
    private(set) var isPlaying = false
    private var intent: PlaybackIntent = .paused
    var playbackRequested: Bool { intent.isRequested }
    private(set) var position: Double = 0
    private(set) var activeOutput: ActiveAudioOutput?
    private(set) var sleepTimer = SleepTimer.off
    private(set) var playbackMode = PlaybackMode.load()
    private(set) var replayGainMode = ReplayGainMode.load()
    private(set) var shuffleMode = ShuffleMode.load()
    private(set) var autoplayEnabled = UserDefaults.standard.bool(forKey: "localAutoplay")
    var autoplaySuspended: Bool { queue.autoplaySuspended }
    var errorMessage: String?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let bindings = PlaybackBindings()
    @ObservationIgnored private var resolveURL: (@MainActor (Track) -> URL?)?
    @ObservationIgnored private var onFirstPlay: (@MainActor (UUID, UUID) -> Bool)?
    @ObservationIgnored private var onListeningProgress: (@MainActor (ListeningProgress) -> Void)?
    @ObservationIgnored private var listeningMeter = ListeningMeter()
    @ObservationIgnored private var lastListeningSave = ContinuousClock.now
    @ObservationIgnored private var readShufflePolicy: @MainActor (ShuffleMode) -> ShufflePolicy = {
        ShufflePolicy(mode: $0)
    }
    @ObservationIgnored private var unavailableTrackIDs: Set<UUID> = []
    @ObservationIgnored private var checkpointStore: PlaybackCheckpointStore?
    @ObservationIgnored private var savedGeneration: UUID?
    @ObservationIgnored private var queueDirty = false
    @ObservationIgnored private var positionDirty = false
    @ObservationIgnored private var lastSave = ContinuousClock.now
    @ObservationIgnored private var itemID = UUID()
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var seekID: UUID?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var autoplayCatalog: (@MainActor () -> LibraryCatalog)?
    @ObservationIgnored private var autoplayTask: Task<Void, Never>?
    @ObservationIgnored private var autoplayTicket: UUID?
    @ObservationIgnored private var skippedForAutoplay: Set<UUID> = []
    @ObservationIgnored private var recentForAutoplay: [UUID] = []

    var currentTrack: Track? { queue.current }
    var duration: Double { currentTrack?.duration ?? 0 }
    var hasPlayableItem: Bool { player.currentItem != nil && player.currentItem?.status != .failed }

    var sleepTimerTargetID: UUID? {
        guard let id = queue.currentEntryID, playbackRequested || position < duration, hasPlayableItem else {
            return nil
        }
        return id
    }

    func attach(
        tracks: [Track], checkpointDirectory: URL, resolveURL: @escaping @MainActor (Track) -> URL?,
        artworkURL: @escaping @MainActor (Track) -> URL?,
        shufflePolicy: @escaping @MainActor (ShuffleMode) -> ShufflePolicy,
        onFirstPlay: @escaping @MainActor (UUID, UUID) -> Bool,
        onListeningProgress: @escaping @MainActor (ListeningProgress) -> Void,
        autoplayCatalog: @escaping @MainActor () -> LibraryCatalog
    ) {
        guard self.resolveURL == nil else { return }
        self.resolveURL = resolveURL
        self.autoplayCatalog = autoplayCatalog
        self.onFirstPlay = onFirstPlay
        readShufflePolicy = shufflePolicy
        self.onListeningProgress = onListeningProgress
        bindings.connect(self, player: player, artworkURL: artworkURL)

        do {
            let store = PlaybackCheckpointStore(directory: checkpointDirectory)
            if let saved = try store.restore(using: tracks) {
                queue = saved.queue
                loadCurrent(playing: false, at: saved.position)
                savedGeneration = saved.generation
                queueDirty = saved.requiresSnapshot
            }
            checkpointStore = store
        } catch {
            // Leave another version's or a temporarily unreadable checkpoint untouched.
            errorMessage = "Playback state could not be opened. You can still play your library."
        }
    }

    func playCollection(_ tracks: [Track], shuffled: Bool) {
        let policy = policyForNewOrder(shuffled)
        guard queue.startCollection(tracks, shuffled: shuffled, policy: policy) != nil else {
            if shuffled, !tracks.isEmpty {
                errorMessage = "No songs are eligible for this shuffle. You can still choose a song to play."
            }
            return
        }
        resetAutoplaySession()
        checkpointQueueChange(loadPlaying: true)
    }

    func select(_ track: Track, from tracks: [Track]) {
        guard tracks.contains(where: { $0.id == track.id }) else { return }
        resetAutoplaySession()
        let policy = policyForNewOrder(queue.isShuffled)
        queue.replace(with: tracks, startingAt: track.id, policy: policy)
        checkpointQueueChange(loadPlaying: true)
    }

    func selectEntry(_ id: UUID) {
        let skipped = id != queue.currentEntryID ? currentTrack?.id : nil
        guard queue.selectEntry(id) != nil else { return }
        if autoplayEnabled, let skipped { skippedForAutoplay.insert(skipped) }
        checkpointQueueChange(loadPlaying: true)
    }

    func enqueue(_ tracks: [Track], at placement: QueuePlacement) {
        guard !tracks.isEmpty else { return }
        let wasEmpty = queue.entries.isEmpty
        queue.enqueue(tracks, at: placement)
        checkpointQueueChange(loadPlaying: wasEmpty ? false : nil)
    }

    // One call is one checkpoint and one item load, so pass a whole multi-selection together.
    func removeEntries(_ ids: [UUID]) {
        let old = queue.currentEntryID
        let count = queue.entries.count
        if autoplayEnabled {
            let removed = Set(ids)
            skippedForAutoplay.formUnion(queue.entries.lazy.filter { removed.contains($0.id) }.map { $0.track.id })
        }
        for id in ids { queue.removeEntry(id) }
        guard queue.entries.count != count else { return }
        checkpointQueueChange(loadPlaying: old != queue.currentEntryID ? playbackRequested : nil)
    }

    func clearQueue(confirmed: PlaybackQueue) {
        let suspended = queue.autoplaySuspended
        guard queue.clearKeepingCurrent(ifMatching: confirmed) else {
            errorMessage = "The queue changed. Review it again before clearing."
            return
        }
        if confirmed.entries.count > 1 || suspended != queue.autoplaySuspended { checkpointQueueChange() }
    }

    func moveQueue(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let previous = queue.entries
        queue.move(fromOffsets: offsets, toOffset: destination)
        guard queue.entries != previous else { return }
        checkpointQueueChange()
    }

    func toggleShuffle() {
        let policy = policyForNewOrder(!queue.isShuffled)
        queue.toggleShuffle(policy: policy)
        checkpointQueueChange()
    }

    private func policyForNewOrder(_ shuffling: Bool) -> ShufflePolicy {
        guard shuffling else { return .standard }
        var policy = readShufflePolicy(shuffleMode)
        policy.excludedTrackIDs.formUnion(unavailableTrackIDs)
        return policy
    }

    func setShuffleMode(_ mode: ShuffleMode) {
        shuffleMode = mode
        mode.save()
    }

    func cycleRepeatMode() {
        queue.cycleRepeatMode()
        checkpointQueueChange()
    }

    func reconcile(with tracks: [Track]) {
        if !unavailableTrackIDs.isEmpty {
            unavailableTrackIDs.formIntersection(tracks.lazy.map(\.id))
        }
        let previousSelection = queue.currentEntryID
        let previousCount = queue.entries.count
        queue.reconcile(with: tracks)
        let selectionChanged = queue.currentEntryID != previousSelection
        // Refresh the same item’s optional attenuation without seeking or restarting it.
        if !selectionChanged { applyPlaybackVolume() }
        // Reconciliation only removes occurrences or refreshes metadata; only removals change the checkpoint.
        guard queue.entries.count != previousCount else { return }
        checkpointQueueChange(loadPlaying: selectionChanged ? playbackRequested : nil)
    }

    func next() {
        let skipped = currentTrack?.id
        guard queue.next() != nil else { return }
        if autoplayEnabled, let skipped { skippedForAutoplay.insert(skipped) }
        checkpointQueueChange(loadPlaying: playbackRequested)
    }

    func previous() {
        if position > 3 || queue.previous() == nil {
            seek(to: 0)
        } else {
            checkpointQueueChange(loadPlaying: playbackRequested)
        }
    }

    func play() {
        // An explicit Play after suspension may start again once an overdue timer has been consumed.
        stopForExpiredSleepTimer()
        startCurrentPlayback()
    }

    private func startCurrentPlayback() {
        guard currentTrack != nil else { return }
        cancelAutoplaySelection()
        if !hasPlayableItem {
            loadCurrent(playing: true, at: position)
            return
        }
        intent.requestPlay()
        if duration > 0, position >= duration {
            endListeningParticipation()
            listeningMeter = ListeningMeter()
            queueDirty = true  // Restarting the same occurrence begins a new generation.
            seek(to: 0)
        } else {
            applyIntentWhenReady()
        }
    }

    func pause() {
        cancelAutoplaySelection()
        suspendListeningInterval()
        intent.pause()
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
        cancelAutoplaySelection()
        suspendListeningInterval()
        position = max(0, min(seconds, duration))
        pendingSeek = position
        seekID = nil
        positionDirty = true
        applyIntentWhenReady()
        saveState()
        bindings.publish(self)
    }

    func setPlaybackMode(_ mode: PlaybackMode) {
        playbackMode = mode
        mode.save()
        applyPlaybackVolume()
    }

    func setReplayGainMode(_ mode: ReplayGainMode) {
        guard playbackMode == .enhanced else { return }
        replayGainMode = mode
        mode.save()
        applyPlaybackVolume()
    }

    private func applyPlaybackVolume() {
        let volume = playbackMode.volume(replayGain: replayGainMode, tags: currentTrack?.replayGain)
        if player.volume != volume { player.volume = volume }
    }

    func setSleepTimer(_ timer: SleepTimer) {
        if case .endOfTrack(let entryID) = timer {
            guard sleepTimerTargetID == entryID else { return }
        }
        sleepTask?.cancel()
        sleepTask = nil
        sleepTimer = timer
        switch timer {
        case .countdown(let deadline):
            sleepTask = Task { [weak self] in
                do { try await ContinuousClock().sleep(until: deadline, tolerance: .zero) } catch { return }
                guard !Task.isCancelled else { return }
                self?.stopForExpiredSleepTimer()
            }
        case .endOfTrack(let entryID):
            // The song may already have ended while its Autoplay suggestion is being ranked.
            if autoplayTicket != nil { stopForExpiredSleepTimer(ending: entryID) }
        case .off: break
        }
    }

    func saveState() {
        guard queueDirty || positionDirty, let checkpointStore else { return }
        lastSave = .now
        do {
            if queueDirty || savedGeneration == nil {
                savedGeneration = try checkpointStore.saveQueue(queue, position: position)
                queueDirty = false
            } else if let generation = savedGeneration, let entryID = queue.currentEntryID {
                try checkpointStore.savePosition(generation: generation, entryID: entryID, position: position)
            }
            positionDirty = false
        } catch {
            errorMessage = "Playback position could not be saved. Check available storage."
        }
    }

    private func checkpointQueueChange(loadPlaying: Bool? = nil) {
        // Mark dirty before replacing the item: a failed load may itself save when pausing.
        queueDirty = true
        if let loadPlaying { loadCurrent(playing: loadPlaying) }
        saveState()
        bindings.publish(self)
    }

    private func loadCurrent(playing: Bool, at start: Double = 0) {
        sleepTimer = sleepTimer.keepingPlayableEntry(queue.currentEntryID)
        cancelAutoplaySelection()
        endListeningParticipation()
        itemID = UUID()
        bindings.disconnectItem()
        player.pause()
        player.replaceCurrentItem(with: nil)
        applyPlaybackVolume()
        seekID = nil
        listeningMeter = ListeningMeter()
        isPlaying = false
        if playing { intent.requestPlay() } else { intent.pause() }
        position = min(max(0, start), duration)
        pendingSeek = position > 0 ? position : nil
        guard let track = currentTrack else {
            pause()
            return
        }
        guard let url = resolveURL?(track), url.isFileURL,
            FileManager.default.fileExists(atPath: url.path)
        else {
            unavailableTrackIDs.insert(track.id)
            sleepTimer = sleepTimer.keepingPlayableEntry(nil)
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
            if let track = currentTrack { unavailableTrackIDs.remove(track.id) }
            applyIntentWhenReady()
        }
    }

    func playbackFailed(_ id: UUID) {
        guard itemID == id else { return }
        if let track = currentTrack { unavailableTrackIDs.insert(track.id) }
        sleepTimer = sleepTimer.keepingPlayableEntry(nil)
        errorMessage = "The audio could not be played. Try another track or import the file again."
        pause()
    }

    private func applyIntentWhenReady() {
        guard player.currentItem?.status == .readyToPlay, seekID == nil else { return }
        if let target = pendingSeek {
            let ticket = UUID()
            seekID = ticket
            player.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: .zero, toleranceAfter: .zero
            ) { @Sendable [weak self] finished in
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
                    // AVPlayer may deliver the end notification before an exact-end seek finishes.
                    if target > 0, target >= self.duration,
                        self.stopForExpiredSleepTimer(ending: self.queue.currentEntryID)
                    {
                        return
                    }
                    self.applyIntentWhenReady()
                    self.transportChanged()
                }
            }
            return
        }
        guard playbackRequested, !stopForExpiredSleepTimer() else { return }
        do {
            if activeOutput == nil {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                activeOutput = ActiveAudioOutput(session)
                // Route activation can outlast the remaining countdown.
                if stopForExpiredSleepTimer() { return }
            }
            player.play()
        } catch {
            errorMessage =
                "Audio output is unavailable. Wait for the interruption to finish or check the current output, then tap Play again."
            pause()
        }
    }

    func transportChanged() {
        let advancing = playbackRequested && player.timeControlStatus == .playing
        if isPlaying && !advancing { suspendListeningInterval() }
        isPlaying = advancing
        if advancing, pendingSeek == nil, let track = currentTrack, let onFirstPlay,
            listeningMeter.begin(record: { onFirstPlay(track.id, $0) })
        {
            lastListeningSave = .now
        }
        if advancing { sampleListening() }
        bindings.publish(self)
    }

    private func sampleListening() {
        guard listeningMeter.eventID != nil, isPlaying, pendingSeek == nil, player.currentItem != nil else { return }
        listeningMeter.sample(
            position: player.currentTime().seconds, uptime: ProcessInfo.processInfo.systemUptime, date: Date())
    }

    func checkpointListening() {
        sampleListening()
        persistListening()
    }

    private func persistListening() {
        lastListeningSave = .now
        guard let listeningEventID = listeningMeter.eventID, let days = listeningMeter.takeChangedDays() else { return }
        onListeningProgress?(ListeningProgress(eventID: listeningEventID, days: days))
    }

    private func suspendListeningInterval() {
        checkpointListening()
        listeningMeter.breakContinuity()
    }

    /// A play interrupted by a privacy change stays unrecorded until the next fresh start.
    func endListeningParticipation(for event: UUID? = nil) {
        if let event, event != listeningMeter.eventID { return }
        suspendListeningInterval()
        listeningMeter.excludeCurrentPlay()
    }

    func updatePosition() {
        guard pendingSeek == nil, player.currentItem != nil else { return }
        let seconds = player.currentTime().seconds
        if seconds.isFinite {
            let updated = max(0, min(seconds, duration))
            if updated != position {
                position = updated
                positionDirty = true
            }
        }
        if isPlaying {
            // Use the already-running media observer as a second opportunity to honor a delayed deadline task.
            if case .countdown = sleepTimer, stopForExpiredSleepTimer() { return }
            if player.timeControlStatus == .playing { sampleListening() } else { listeningMeter.breakContinuity() }
            if listeningMeter.eventID != nil, lastListeningSave.duration(to: .now) >= .seconds(60) {
                persistListening()
            }
            if lastSave.duration(to: .now) >= .seconds(15) { saveState() }
        }
    }

    /// Every natural continuation checks the same item, timer and transport intent before touching the queue.
    private func canContinueAfterEnd(_ id: UUID) -> Bool {
        guard itemID == id, pendingSeek == nil, seekID == nil else { return false }
        // Ignore an end notification queued before a seek back into the same item.
        let end = player.currentItem?.duration.seconds ?? .nan
        let now = player.currentTime().seconds
        if end.isFinite, now.isFinite, now + 0.5 < end { return false }
        return !stopForExpiredSleepTimer(ending: queue.currentEntryID) && playbackRequested
    }

    func reachedEnd(_ id: UUID) {
        guard canContinueAfterEnd(id) else { return }
        endListeningParticipation()
        if autoplayEnabled, let current = currentTrack?.id {
            recentForAutoplay.removeAll { $0 == current }
            recentForAutoplay.append(current)
            if recentForAutoplay.count > 5 { recentForAutoplay.removeFirst() }
        }
        if queue.advanceAfterEnd() != nil {
            checkpointQueueChange(loadPlaying: true)
        } else if autoplayEnabled, !autoplaySuspended, let seed = currentTrack, let input = autoplayCatalog?() {
            position = duration
            positionDirty = true
            selectAutoplay(after: seed, endID: id, catalog: input)
        } else {
            stopAtEnd()
        }
    }

    func setAutoplay(_ enabled: Bool) {
        let selectingAtEnd = autoplayTicket != nil
        autoplayEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "localAutoplay")
        let suspended = queue.autoplaySuspended
        resetAutoplaySession()
        queue.resumeAutoplay()
        if suspended { checkpointQueueChange() }
        if !enabled, selectingAtEnd {
            cancelAutoplaySelection()
            if canContinueAfterEnd(itemID) {
                if queue.advanceAfterEnd() != nil {
                    checkpointQueueChange(loadPlaying: true)
                } else {
                    stopAtEnd()
                }
            }
        }
    }

    private func resetAutoplaySession() {
        skippedForAutoplay.removeAll()
        recentForAutoplay.removeAll()
    }

    private func stopAtEnd() {
        position = duration
        positionDirty = true
        pause()
    }

    @discardableResult
    func stopForExpiredSleepTimer(ending entryID: UUID? = nil) -> Bool {
        guard sleepTimer.shouldPause(ending: entryID) else { return false }
        setSleepTimer(.off)
        if entryID != nil { stopAtEnd() } else { pause() }
        return true
    }

    private func cancelAutoplaySelection() {
        autoplayTicket = nil
        autoplayTask?.cancel()
        autoplayTask = nil
    }

    private func selectAutoplay(after seed: Track, endID: UUID, catalog: LibraryCatalog) {
        let excluded = catalog.hiddenTrackIDs.union(skippedForAutoplay).union(recentForAutoplay).union(
            unavailableTrackIDs)
        cancelAutoplaySelection()
        let ticket = UUID()
        autoplayTicket = ticket
        let ranking = Task.detached(priority: .userInitiated) {
            try catalog.listeningLibrary.autoplayCandidates(after: seed, excluding: excluded)
        }
        autoplayTask = Task { [weak self] in
            let songs = try? await withTaskCancellationHandler(
                operation: { try await ranking.value }, onCancel: { ranking.cancel() })
            guard !Task.isCancelled, let self, self.autoplayTicket == ticket else { return }
            self.autoplayTicket = nil
            self.autoplayTask = nil
            guard self.canContinueAfterEnd(endID) else { return }
            // A manual enqueue or repeat change while evaluating wins over every recommendation.
            if self.queue.advanceAfterEnd() != nil {
                self.checkpointQueueChange(loadPlaying: true)
                return
            }
            if self.autoplayEnabled, !self.autoplaySuspended, let current = self.autoplayCatalog?(),
                let song = songs?.lazy.compactMap({ candidate in
                    current.tracks.first { $0.id == candidate.id }
                }).first(where: {
                    !current.hiddenTrackIDs.contains($0.id) && !self.skippedForAutoplay.contains($0.id)
                        && !self.unavailableTrackIDs.contains($0.id) && self.resolveURL?($0) != nil
                }),
                self.queue.continueWithAutoplay(song)
            {
                self.checkpointQueueChange(loadPlaying: true)
            } else {
                self.stopAtEnd()
            }
        }
    }

    func interruptionBegan() {
        cancelAutoplaySelection()
        suspendListeningInterval()
        intent.interruptionBegan()
        player.pause()
        activeOutput = nil
        isPlaying = false
        bindings.publish(self)
        saveState()
    }

    func interruptionEnded(shouldResume: Bool) {
        guard !stopForExpiredSleepTimer(), intent.interruptionEnded(shouldResume: shouldResume) else { return }
        if duration > 0, position >= duration, stopForExpiredSleepTimer(ending: queue.currentEntryID) { return }
        startCurrentPlayback()
    }

    func routeChanged(_ reason: UInt?) {
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            // Do not suddenly expose private headphone playback through the speaker.
            pause()
        } else if activeOutput != nil {
            activeOutput = ActiveAudioOutput(AVAudioSession.sharedInstance())
        }
    }

    private func deactivateSession() {
        guard activeOutput != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        activeOutput = nil
    }
}

/// Captured after activation and on route notifications, never from the playhead clock.
struct ActiveAudioOutput {
    let route: String
    let sampleRate: Double
    let channels: Int

    init(_ session: AVAudioSession) {
        let ports = session.currentRoute.outputs.map { port in
            let name = port.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind: String =
                switch port.portType {
                case .builtInSpeaker: "Speaker"
                case .builtInReceiver: "Receiver"
                case .headphones: "Wired headphones"
                case .lineOut: "Line out"
                case .usbAudio: "USB audio"
                case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: "Bluetooth"
                case .airPlay: "AirPlay"
                case .carAudio: "Car audio"
                default: port.portType.rawValue
                }
            if name.isEmpty { return kind }
            if kind.isEmpty || name.caseInsensitiveCompare(kind) == .orderedSame { return name }
            return "\(name) (\(kind))"
        }.filter { !$0.isEmpty }
        route = ports.isEmpty ? "Unknown" : ports.joined(separator: ", ")
        sampleRate = session.sampleRate
        channels = session.outputNumberOfChannels
    }
}
