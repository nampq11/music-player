import Foundation
import PlayerCore
import Testing

private struct RecoveryLibrary {
    let storage: LibraryStorage
    let songs: [Track]

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let storage = try LibraryStorage(at: root)
        self.storage = storage
        songs = try ["One", "Two", "Three"].map { title in
            let id = UUID()
            let track = Track(
                id: id, fileName: "\(id).wav", title: title, artist: "Fixture", album: "Fixture",
                duration: 60, format: "WAV", byteCount: 0)
            let url = try #require(storage.audioURL(for: track))
            // These regular-file placeholders test availability, not a decoder. No audio is played.
            try Data().write(to: url)
            return track
        }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: storage.root) }
}

private enum Edit: CaseIterable { case libraryReplacement, searchSelection, clear, remove, reorder }

@Test(arguments: Edit.allCases)
private func undoRestoresTheExactPreEditOccurrencesAndPlayhead(_ edit: Edit) async throws {
    let library = try RecoveryLibrary()
    defer { library.cleanUp() }
    let songs = library.songs
    let ordered = [songs[0], songs[1], songs[0], songs[2]]
    var queue = PlaybackQueue()
    queue.startCollection(ordered, shuffled: false)
    let current = queue.entries[2].id
    queue.selectEntry(current)
    queue.toggleShuffle()
    queue.cycleRepeatMode()
    let previous = queue
    let undo = try #require(PlaybackBookmark(beforeEditing: queue, position: 17.25))

    switch edit {
    case .libraryReplacement:
        queue.startCollection([songs[1]], shuffled: false)
    case .searchSelection:
        queue.replace(with: [songs[2], songs[1]], startingAt: songs[1].id)
    case .clear:
        let cleared = queue.clearKeepingCurrent(ifMatching: previous)
        #expect(cleared)
    case .remove:
        queue.removeEntry(current)
    case .reorder:
        queue.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
    }
    #expect(queue.entries != previous.entries)
    let recovered = try await undo.recoverQueue(using: songs, in: library.storage, excluding: [])
    #expect(recovered.queue.entries == previous.entries)
    #expect(recovered.queue.currentEntryID == current && recovered.position == 17.25)
    #expect(recovered.queue.isShuffled && recovered.queue.repeatMode == .all && !recovered.queue.autoplaySuspended)
    #expect(recovered.missingOccurrences == 0)
    var unshuffled = recovered.queue
    unshuffled.toggleShuffle()
    #expect(unshuffled.tracks == ordered && unshuffled.currentEntryID == current)
}

@Test private func recoveryOnlyAdmitsLiveReadableFilesAndCountsMissingOccurrences() async throws {
    let library = try RecoveryLibrary()
    defer { library.cleanUp() }
    let songs = library.songs
    let files = FileManager.default
    var queue = PlaybackQueue()
    queue.startCollection([songs[0], songs[1], songs[0], songs[2]], shuffled: false)
    let previous = try #require(PlaybackBookmark(beforeEditing: queue, position: 31))
    // A missing selected track, a remaining symlink, and a removed catalog entry must not be reintroduced.
    let missing = try #require(library.storage.audioURL(for: songs[0]))
    try files.removeItem(at: missing)
    let kept = try #require(library.storage.audioURL(for: songs[1]))
    let link = try #require(library.storage.audioURL(for: songs[2]))
    try files.removeItem(at: link)
    try files.createSymbolicLink(at: link, withDestinationURL: kept)
    let partial = try await previous.recoverQueue(using: songs, in: library.storage, excluding: [])
    #expect(partial.queue.entries == [queue.entries[1]])
    #expect(partial.position == 0 && partial.missingOccurrences == 3)
    let deleted = try await previous.recoverQueue(using: [songs[0], songs[2]], in: library.storage, excluding: [])
    #expect(deleted.queue.entries.isEmpty && deleted.missingOccurrences == 4)
    let failedDecoder = try await previous.recoverQueue(using: songs, in: library.storage, excluding: [songs[1].id])
    #expect(failedDecoder.queue.entries.isEmpty && failedDecoder.missingOccurrences == 4)
    #expect(try Data(contentsOf: kept).isEmpty)
}

@Test private func undoHasOneGenerationPerEditAndALimitWithoutTruncatingTheQueue() throws {
    let library = try RecoveryLibrary()
    defer { library.cleanUp() }
    let song = library.songs[0]
    var queue = PlaybackQueue()
    #expect(PlaybackBookmark(beforeEditing: queue, position: 0) == nil)
    for _ in 0..<PlaybackBookmark.undoEntryLimit { queue.enqueue(song) }
    let first = try #require(PlaybackBookmark(beforeEditing: queue, position: 50))
    let selected = try #require(queue.currentEntryID)
    queue.removeEntry(selected)
    let second = try #require(PlaybackBookmark(beforeEditing: queue, position: 0))
    #expect(first.generation != second.generation)
    // A rapid second edit recovers its own predecessor, not the state before both edits.
    let immediatelyBefore = try second.restore(using: [song])
    #expect(immediatelyBefore.queue.entries == queue.entries && immediatelyBefore.position == 0)
    #expect(immediatelyBefore.queue.currentEntryID != selected)
    queue.enqueue([song, song], at: .last)
    #expect(PlaybackBookmark(beforeEditing: queue, position: 0) == nil)
    #expect(queue.entries.count == PlaybackBookmark.undoEntryLimit + 1)
}

@Test private func committingUndoIsAtomicAndCannotReuseTheEditedQueuesPosition() async throws {
    let library = try RecoveryLibrary()
    defer { library.cleanUp() }
    let songs = library.songs
    let store = PlaybackCheckpointStore(directory: library.storage.root)
    var queue = PlaybackQueue()
    queue.startCollection(songs, shuffled: false)
    let original = try #require(PlaybackBookmark(beforeEditing: queue, position: 13))
    let previouslySelected = try #require(queue.currentEntryID)
    queue.removeEntry(queue.entries[2].id)
    let edited = try store.saveQueue(queue, position: 27)
    try store.savePosition(generation: edited, entryID: previouslySelected, position: 40)
    // Preparation is side-effect free: killing the app here restores the last committed edit, not the Undo history.
    let saved = try await original.recoverQueue(using: songs, in: library.storage, excluding: [])
    let beforeCommit = try #require(try store.restore(using: songs))
    #expect(
        beforeCommit.generation == edited && beforeCommit.queue.entries == queue.entries && beforeCommit.position == 40)
    let generation = try store.saveQueue(saved.queue, position: saved.position)
    #expect(generation != edited)
    let reboot = try #require(try store.restore(using: songs))
    #expect(reboot.queue.entries == saved.queue.entries && reboot.queue.currentEntryID == previouslySelected)
    #expect(reboot.position == 13 && reboot.generation == generation)
    let files = try FileManager.default.contentsOfDirectory(atPath: library.storage.root.path)
    #expect(Set(files) == ["Music", "Artwork", "library.sqlite3", "playback.json", "playback-position.json"])
}
