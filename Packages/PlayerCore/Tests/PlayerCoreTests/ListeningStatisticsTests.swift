import Foundation
import Testing

@testable import PlayerCore

private func listeningTrack(_ title: String = "A", albumArtist: String? = nil) -> Track {
    let id = UUID()
    return Track(
        id: id, fileName: "\(id).wav", title: title, artist: "Performer \(title)", album: "Shared",
        duration: 120, format: "WAV", byteCount: 10, albumTags: AlbumTags(artist: albumArtist))
}

private let january = Date(timeIntervalSince1970: 1_735_689_600)  // Wednesday, Jan 1 2025 UTC.

@Test func confirmedStartDeduplicatesAndRealTimeIgnoresPauseSeekStallAndPrivateListening() throws {
    var meter = ListeningMeter()
    var starts = 0
    func record(_: UUID) -> Bool {
        starts += 1
        return true
    }
    let firstAccepted = meter.begin(record: record)
    #expect(firstAccepted)
    let resumedExcluded = !meter.begin(record: record)
    #expect(resumedExcluded)
    func sample(_ position: Double, _ uptime: Double) {
        meter.sample(position: position, uptime: uptime, date: january.addingTimeInterval(uptime))
    }
    sample(0, 0)
    sample(0.5, 0.5)
    sample(0.5, 1)
    meter.breakContinuity()  // Pause, interrupt, route loss or seek.
    sample(75, 601)
    sample(76, 602)
    sample(106, 602.5)  // Unexpected position jump, even without a seek callback.
    sample(107, 603.5)
    sample(80, 604.5)  // Rewind does not subtract time.
    sample(81, 605.5)
    let secondsWereMeasured = meter.takeChangedDays()?.values.reduce(0, +) == 3.5
    #expect(secondsWereMeasured)
    let alreadyCheckpointed = meter.takeChangedDays() == nil
    #expect(alreadyCheckpointed)
    meter.excludeCurrentPlay()
    let excludedAfterSwitch = !meter.begin(record: record)
    #expect(excludedAfterSwitch)
    sample(82, 606.5)
    sample(83, 607.5)
    let noPrivateProgress = meter.eventID == nil && meter.takeChangedDays() == nil
    #expect(noPrivateProgress)
    var next = ListeningMeter()
    let firstPrivateStartExcluded = !next.begin { _ in false }
    #expect(firstPrivateStartExcluded)  // Private at actual first start.
    let doesNotInventPrivateStart = !next.begin(record: record)
    #expect(doesNotInventPrivateStart)  // Turning it off mid-play must not invent the start.
    var repeatPlay = ListeningMeter()
    let nextAccepted = repeatPlay.begin(record: record)
    #expect(nextAccepted)
    #expect(starts == 2)
}

@Test func measuredAudioCrossesUTCMidnightButStartDoesNotMoveAndRangeRemovalIsExact() throws {
    let song = listeningTrack()
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    var meter = ListeningMeter()
    let start = january.addingTimeInterval(-1)
    let midnightStartRecorded = meter.begin { catalog.recordPlay(song.id, on: start, eventID: $0) }
    #expect(midnightStartRecorded)
    let event = try #require(meter.eventID)
    meter.sample(position: 119, uptime: 1, date: start)
    meter.sample(position: 121, uptime: 3, date: january.addingTimeInterval(1))
    let measured = meter.takeChangedDays()
    let days = try #require(measured)
    let update = ListeningProgress(eventID: event, days: days)
    let firstUpdateApplied = catalog.applyListeningProgress(update)
    #expect(firstUpdateApplied)
    let retryIdempotent = catalog.applyListeningProgress(update)
    #expect(retryIdempotent)
    let december = catalog.listeningReport(period: .month, at: january, previous: true)
    let januaryReport = catalog.listeningReport(period: .month, at: january)
    #expect(december.total.plays == 1 && december.total.listenedSeconds == 1 && december.total.lastPlayed == start)
    #expect(
        januaryReport.total.plays == 0 && januaryReport.total.listenedSeconds == 1
            && januaryReport.total.lastPlayed == nil)
    #expect(catalog.listeningTotals[song.id]?.listenedSeconds == 2)
    let interval = try #require(december.interval)
    let previewsAccurateDeletion = catalog.removeListening(in: interval)
    #expect(previewsAccurateDeletion)
    let pastCheckpointRejected = catalog.history.isEmpty && !catalog.applyListeningProgress(update)
    #expect(pastCheckpointRejected)
    #expect(catalog.listeningTotals[song.id]?.listenedSeconds == 1 && catalog.listeningTotals[song.id]?.plays == 0)
    let partialDayRefused = !catalog.removeListening(
        in: DateInterval(start: january.addingTimeInterval(10), duration: 86_400))
    #expect(partialDayRefused)
    catalog.clearHistory()
    #expect(catalog.listeningTotals.isEmpty)
}

@Test func individualRemovalReranksArtistsAlbumsAndLastPlayedWithoutDroppingOtherOccurrences() throws {
    let a = listeningTrack("A", albumArtist: "Various")
    let b = listeningTrack("B", albumArtist: "Various")
    let c = listeningTrack("C", albumArtist: "Another album artist")
    var catalog = LibraryCatalog()
    for song in [a, b, c] { try catalog.insert(song) }
    let one = UUID()
    let two = UUID()
    let three = UUID()
    let day = try #require(ListeningPeriod.day(january))
    let firstPlay = catalog.recordPlay(a.id, on: january, eventID: one)
    #expect(firstPlay)
    let duplicateRejected = !catalog.recordPlay(a.id, on: january, eventID: one)
    #expect(duplicateRejected)
    let firstProgress = catalog.applyListeningProgress(.init(eventID: one, days: [day: 30]))
    #expect(firstProgress)
    let secondPlay = catalog.recordPlay(b.id, on: january, eventID: two)
    #expect(secondPlay)
    let secondProgress = catalog.applyListeningProgress(.init(eventID: two, days: [day: 20]))
    #expect(secondProgress)
    let lastPlay = catalog.recordPlay(a.id, on: january.addingTimeInterval(600), eventID: three)
    #expect(lastPlay)
    let lastProgress = catalog.applyListeningProgress(.init(eventID: three, days: [day: 45]))
    #expect(lastProgress)
    catalog.recordPlay(c.id, on: january)
    let before = catalog.listeningReport()
    #expect(before.rankedTracks(in: catalog.tracks).map(\.id) == [a.id, b.id, c.id])
    #expect(before.groups(in: catalog.tracks).albums.count == 2)
    #expect(before.groups(in: catalog.tracks).albums.first?.total.listenedSeconds == 95)
    catalog.removeHistoryEvent(three)
    #expect(catalog.listeningTotals[a.id] == ListeningTotal(plays: 1, listenedSeconds: 30, lastPlayed: january))
    #expect(catalog.listeningReport().groups(in: catalog.tracks).artists.count == 3)
    try catalog.remove(a.id)
    #expect(catalog.listeningTotals[a.id] == nil && catalog.listeningTotals[b.id]?.listenedSeconds == 20)
}

@Test func oldCatalogKeepsOnlyKnownStartsAndExportNeverLeaksMediaPathsOrFilenames() throws {
    let song = listeningTrack()
    let original = try JSONSerialization.jsonObject(with: JSONEncoder().encode(song))
    let event: [String: Any] = [
        "id": UUID().uuidString, "trackID": song.id.uuidString, "date": january.timeIntervalSinceReferenceDate,
    ]
    let old: [String: Any] = [
        "version": 1, "tracks": [original], "playlists": [], "favoriteIDs": [], "history": [event],
    ]
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(catalog.listeningTotals[song.id] == ListeningTotal(plays: 1, lastPlayed: january, unmeasuredPlays: 1))
    let summary = catalog.listeningReport(period: .year, at: january)
    let exported = try summary.export(library: catalog.tracks)
    let text = String(decoding: exported, as: UTF8.self)
    #expect(text.contains("2025-01-01T00:00:00Z") && text.contains("unmeasuredPlays"))
    #expect(!text.contains(song.fileName) && !text.contains(song.id.uuidString) && !text.contains("fileName"))
    #expect(!text.contains("contentHash") && !text.contains("trackID") && !text.contains("audioData"))
    try catalog.remove(song.id)
    #expect(catalog.listeningTotals.isEmpty)
}

@Test func dailyDetailIsBoundedAndOldPartialRangesCannotPretendToBeCompleteOrDeletable() throws {
    let song = listeningTrack()
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    let count = LibraryCatalog.historyLimit + ListeningArchive.dayLimit + 3
    for index in 0..<count {
        let date = january.addingTimeInterval(Double(index * 86_400))
        catalog.recordPlay(song.id, on: date)
    }
    #expect(catalog.history.count == 500 && catalog.listeningTotals[song.id]?.plays == count)
    let first = catalog.listeningReport(period: .week, at: january)
    let firstInterval = try #require(first.interval)
    #expect(firstInterval.start == january.addingTimeInterval(-2 * 86_400))  // ISO Monday.
    #expect(!first.hasPeriodDetail && first.tracks.isEmpty)
    #expect(throws: CatalogError.invalidIndex) { try first.export(library: catalog.tracks) }
    let unavailableRangeRefused = !catalog.removeListening(in: firstInterval)
    #expect(unavailableRangeRefused)
    let last = catalog.listeningReport(period: .year, at: january.addingTimeInterval(Double((count - 1) * 86_400)))
    #expect(last.hasPeriodDetail && last.total.plays > 0)
    let data = try JSONEncoder().encode(catalog)
    #expect(data.count < 300_000)
    let restored = try JSONDecoder().decode(LibraryCatalog.self, from: data)
    #expect(restored.listeningTotals == catalog.listeningTotals)
    catalog.clearHistory()
    #expect(catalog.listeningReport(period: .week, at: january).hasPeriodDetail)
    #expect(catalog.listeningTotals.isEmpty && catalog.history.isEmpty)
}

@Test func compactProgressSurvivesRestartIsBoundedAndCannotResurrectDeletedListening() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    let song = listeningTrack()
    let event = UUID()
    let day = try #require(ListeningPeriod.day(january))
    var catalog = LibraryCatalog()
    try catalog.insert(song)
    catalog.recordPlay(song.id, on: january, eventID: event)
    try storage.save(catalog)
    let before = try Data(contentsOf: storage.index)
    try storage.saveListeningProgress(.init(eventID: event, days: [day: 42]))
    #expect(try Data(contentsOf: storage.index) == before)
    var restored = try storage.load()
    #expect(restored.listeningTotals[song.id]?.listenedSeconds == 42)
    #expect(throws: CatalogError.invalidIndex) {
        try storage.saveListeningProgress(.init(eventID: event, days: [day: -.infinity]))
    }
    let olderSnapshotAccepted = restored.applyListeningProgress(.init(eventID: event, days: [day: 2]))
    #expect(olderSnapshotAccepted)
    #expect(restored.listeningTotals[song.id]?.listenedSeconds == 42)
    let result = try storage.commitRemoval([song.id], from: restored)
    #expect(
        result.catalog.listeningTotals.isEmpty
            && !FileManager.default.fileExists(atPath: root.appendingPathComponent("listening-progress.json").path))
    try storage.saveListeningProgress(.init(eventID: event, days: [day: 42]))
    #expect(try storage.load().listeningTotals.isEmpty)
    try storage.discardListeningProgress()
}

@Test func busyDayCompactsWithoutGrowingAnUnboundedArchiveOrLosingLifetimeData() throws {
    let startDay = try #require(ListeningPeriod.day(january))
    var archive = ListeningArchive()
    var identifiers = Set<UUID>()
    for _ in 0...ListeningArchive.rowLimit {
        let id = UUID()
        identifiers.insert(id)
        archive.add(ListeningTotal(plays: 1, listenedSeconds: 2, lastPlayed: january), on: startDay, trackID: id)
    }
    archive.compact()
    #expect(archive.days.isEmpty && archive.lifetime.count == identifiers.count)
    #expect(archive.isValid(for: identifiers))
    let full = ListeningReport(history: [], archive: archive, interval: nil)
    #expect(full.total.plays == identifiers.count && full.total.listenedSeconds == Double(identifiers.count * 2))
    archive.removeTracks(identifiers)
    #expect(archive.isValid(for: []) && archive.compactedThrough == nil && archive.lifetime.isEmpty)
}

@Test func organizationBackupDoesNotCopyListeningButRestoringItPreservesThisDevicesListening() throws {
    let song = listeningTrack()
    let digest = String(repeating: "b", count: 64)
    let fingerprint: (Track) -> LibraryBackup.Fingerprint? = { (digest, $0.byteCount) }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root)
    var source = LibraryCatalog()
    try source.insert(song)
    let noHistory = try LibraryBackup(catalog: source, songOrder: .album, fingerprint: fingerprint)
    let baseline = try noHistory.encoded { _ in digest }
    source.recordPlay(song.id, on: january)
    let id = try #require(source.activeListeningEventID)
    let day = try #require(ListeningPeriod.day(january))
    _ = source.applyListeningProgress(.init(eventID: id, days: [day: 123]))
    let withHistory = try LibraryBackup(catalog: source, songOrder: .album, fingerprint: fingerprint)
    func manifest(_ envelope: Data) throws -> NSDictionary {
        let json = try #require(JSONSerialization.jsonObject(with: envelope) as? [String: Any])
        let encoded = try #require(json["manifest"] as? String)
        let data = try #require(Data(base64Encoded: encoded))
        return try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }
    let unchanged = try manifest(withHistory.encoded { _ in digest })
    #expect(try unchanged.isEqual(manifest(baseline)))
    var local = LibraryCatalog()
    try local.insert(song)
    local.recordPlay(song.id, on: january.addingTimeInterval(25))
    let localID = try #require(local.activeListeningEventID)
    _ = local.applyListeningProgress(.init(eventID: localID, days: [day: 2]))
    try storage.save(local)
    let preview = try withHistory.preview(in: local, fingerprint: fingerprint)
    let restored = try preview.restore(replacing: local, in: storage)
    #expect(restored.listeningTotals[song.id]?.listenedSeconds == 2)
    #expect(restored.listeningTotals[song.id]?.lastPlayed == january.addingTimeInterval(25))
}

@Test func privacyToggleBeforeActualPlaybackDoesNotDiscardTheNextPublicStart() {
    var meter = ListeningMeter()
    meter.excludeCurrentPlay()
    let accepted = meter.begin { _ in true }
    #expect(accepted)
    meter.excludeCurrentPlay()
    let resumed = meter.begin { _ in true }
    #expect(!resumed)
}
