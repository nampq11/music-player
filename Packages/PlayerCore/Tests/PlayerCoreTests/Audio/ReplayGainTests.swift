import Foundation
import Testing

@testable import PlayerCore

@Test func replayGainNeverBoostsAndUsesMatchingFallbackAndPeaks() throws {
    let tags = ReplayGainTags(trackGain: -6, albumGain: -3, trackPeak: 1.2, albumPeak: 1.5)
    #expect(ReplayGainMode.off.volume(for: tags) == 1)
    #expect(abs(ReplayGainMode.track.volume(for: tags) - 0.501_187) < 0.000_001)
    #expect(abs(ReplayGainMode.album.volume(for: tags) - (2.0 / 3.0)) < 0.000_001)
    #expect(ReplayGainMode.track.volume(for: ReplayGainTags(trackGain: 7, trackPeak: 0.2)) == 1)
    #expect(ReplayGainMode.album.volume(for: ReplayGainTags(albumGain: 0, albumPeak: 2)) == 0.5)
    #expect(ReplayGainMode.track.volume(for: ReplayGainTags(albumGain: -20)) == 0.1)
    #expect(ReplayGainMode.album.volume(for: ReplayGainTags(trackGain: -20)) == 0.1)
    #expect(ReplayGainMode.track.volume(for: ReplayGainTags(trackGain: -40)) == 0.01)
    #expect(ReplayGainMode.track.volume(for: ReplayGainTags(trackPeak: 2)) == 1)
    #expect(ReplayGainMode.album.volume(for: nil) == 1)
    let invalid = ReplayGainTags(trackGain: .nan, albumGain: -41, trackPeak: .infinity, albumPeak: -1)
    #expect(invalid == ReplayGainTags())
    let damaged = Data(#"{"trackGain":-1e100,"albumGain":"-6","trackPeak":-0.1,"albumPeak":1.1}"#.utf8)
    #expect(try JSONDecoder().decode(ReplayGainTags.self, from: damaged) == ReplayGainTags(albumPeak: 1.1))
    for gain in -40...40 {
        for peak in [0, 0.1, 0.9, 1, 1.01, 2, 16.0] {
            let level = ReplayGainMode.track.volume(for: ReplayGainTags(trackGain: Double(gain), trackPeak: peak))
            #expect(level.isFinite && (0...1).contains(level) && Double(level) * peak <= 1)
        }
    }
}

@Test func replayGainPreferenceDefaultsOffAndSurvivesReload() throws {
    let name = "ReplayGainTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(ReplayGainMode.load(from: defaults) == .off)
    ReplayGainMode.album.save(to: defaults)
    let reopened = try #require(UserDefaults(suiteName: name))
    #expect(ReplayGainMode.load(from: reopened) == .album)
    ReplayGainMode.track.save(to: reopened)
    #expect(ReplayGainMode.load(from: defaults) == .track)
    defaults.set("invalid", forKey: "replayGainMode")
    #expect(ReplayGainMode.load(from: defaults) == .off)
}

@Test func playbackModeMigrationPreservesOnlyExplicitGainOptIn() throws {
    for previous: ReplayGainMode? in [nil, .off, .track, .album] {
        let name = "PlaybackModeMigration-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        if let previous { previous.save(to: defaults) }
        let expected: PlaybackMode = (previous == .track || previous == .album) ? .enhanced : .direct
        #expect(PlaybackMode.load(from: defaults) == expected)
        #expect(ReplayGainMode.load(from: defaults) == (previous ?? .off))
        #expect(defaults.string(forKey: "playbackMode") == expected.rawValue)
        // Migration is recorded once. A later gain choice cannot implicitly switch the mode.
        ReplayGainMode.track.save(to: defaults)
        #expect(PlaybackMode.load(from: defaults) == expected)
        ReplayGainMode.off.save(to: defaults)
        #expect(PlaybackMode.load(from: defaults) == expected)
    }
}

@Test func invalidPlaybackModeNeverEnablesSavedGain() throws {
    let name = "PlaybackModeInvalid-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set("invalid", forKey: "replayGainMode")
    #expect(PlaybackMode.load(from: defaults) == .direct)
    ReplayGainMode.album.save(to: defaults)
    for invalid: Any in ["unknown", 1, true, ["enhanced"]] {
        defaults.set(invalid, forKey: "playbackMode")
        let mode = PlaybackMode.load(from: defaults)
        #expect(mode == .direct)
        #expect(mode.volume(replayGain: ReplayGainMode.load(from: defaults), tags: ReplayGainTags(albumGain: -9)) == 1)
    }
}

@Test func directBypassesAllGainModesAndRetainsSelectionForEnhanced() throws {
    let tags = ReplayGainTags(trackGain: -12, albumGain: -6, trackPeak: 2, albumPeak: 3)
    for gain in ReplayGainMode.allCases {
        #expect(PlaybackMode.direct.volume(replayGain: gain, tags: tags) == 1)
        #expect(PlaybackMode.direct.volume(replayGain: gain, tags: nil) == 1)
        #expect(PlaybackMode.enhanced.volume(replayGain: gain, tags: tags) == gain.volume(for: tags))
    }
    let name = "PlaybackModeSwitch-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(PlaybackMode.load(from: defaults) == .direct)
    PlaybackMode.enhanced.save(to: defaults)
    ReplayGainMode.album.save(to: defaults)
    let attenuation = ReplayGainMode.album.volume(for: tags)
    #expect(attenuation < 1)
    #expect(PlaybackMode.load(from: defaults).volume(replayGain: .album, tags: tags) == attenuation)
    PlaybackMode.direct.save(to: defaults)
    let reopened = try #require(UserDefaults(suiteName: name))
    let savedGain = ReplayGainMode.load(from: reopened)
    #expect(savedGain == .album)
    #expect(PlaybackMode.load(from: reopened).volume(replayGain: savedGain, tags: tags) == 1)
    PlaybackMode.enhanced.save(to: reopened)
    #expect(PlaybackMode.load(from: defaults).volume(replayGain: savedGain, tags: tags) == attenuation)
}

@Test func playbackModeGateAppliesAcrossQueueTransitionsAndRestore() throws {
    func song(_ gain: Double?) -> Track {
        let id = UUID()
        return Track(
            id: id, fileName: "\(id).wav", title: "Synthetic", artist: "Test", album: "Test",
            duration: 5, format: "WAV", byteCount: 100, replayGain: gain.map { ReplayGainTags(trackGain: $0) })
    }
    let tracks = [song(-6), song(-18), song(nil)]
    var queue = PlaybackQueue()
    queue.replace(with: tracks, startingAt: tracks[0].id)
    let selection = queue.currentEntryID
    let saved = PlaybackBookmark(queue: queue, position: 2)
    for expected: Float in [
        ReplayGainMode.track.volume(for: tracks[0].replayGain),
        ReplayGainMode.track.volume(for: tracks[1].replayGain), 1,
    ] {
        let tags = queue.current?.replayGain
        #expect(PlaybackMode.direct.volume(replayGain: .track, tags: tags) == 1)
        #expect(PlaybackMode.enhanced.volume(replayGain: .track, tags: tags) == expected)
        _ = queue.next()
    }
    let restored = try saved.restore(using: tracks)
    #expect(restored.queue.currentEntryID == selection && restored.position == 2)
    #expect(PlaybackMode.direct.volume(replayGain: .track, tags: restored.queue.current?.replayGain) == 1)
    #expect(
        PlaybackMode.enhanced.volume(replayGain: .track, tags: restored.queue.current?.replayGain)
            == ReplayGainMode.track.volume(for: tracks[0].replayGain))
}

private func little32(_ number: Int) -> [UInt8] {
    (0..<4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) }
}

private func syncSafe32(_ number: Int) -> [UInt8] {
    [21, 14, 7, 0].map { UInt8((number >> $0) & 127) }
}

private func id3(_ values: [(String, String)], version: UInt8 = 3, encoding: UInt8 = 0) -> Data {
    var frames = Data()
    for (key, value) in values {
        let text: [UInt8]
        if encoding == 1 {
            // Each UTF-16 string carries the same little-endian byte-order marker.
            let name: [UInt8] =
                [255, 254] + key.utf16.flatMap { code -> [UInt8] in Array(little32(Int(code)).prefix(2)) }
            let body: [UInt8] =
                [255, 254] + value.utf16.flatMap { code -> [UInt8] in Array(little32(Int(code)).prefix(2)) }
            text = name + [0, 0] + body
        } else {
            text = Array("\(key)\0\(value)".utf8)
        }
        let content = [encoding] + text
        frames.append(contentsOf: "TXXX".utf8)
        frames.append(contentsOf: version == 4 ? syncSafe32(content.count) : little32(content.count).reversed())
        frames.append(contentsOf: [0, 0])
        frames.append(contentsOf: content)
    }
    return Data(Array("ID3".utf8) + [version, 0, 0] + syncSafe32(frames.count)) + frames
}

private func flac(_ comments: [String]) -> Data {
    let vendor = Array("Synthetic test".utf8)
    var data = Data(little32(vendor.count) + vendor + little32(comments.count))
    for comment in comments {
        data.append(contentsOf: little32(comment.utf8.count))
        data.append(contentsOf: comment.utf8)
    }
    let length = Array(little32(data.count).prefix(3).reversed())
    return Data("fLaC".utf8) + Data([0, 0, 0, 34]) + Data(repeating: 0, count: 34) + Data([132] + length) + data
}

private func readTags(_ bytes: Data) throws -> ReplayGainTags {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("fixture")
    try bytes.write(to: file)
    let result = try ReplayGainTags.read(from: file)
    #expect(try Data(contentsOf: file) == bytes)
    return result
}

@Test func readsPlainID3AndFlacTagsAndPreservesSourceBytes() throws {
    let values = [
        ("REPLAYGAIN_TRACK_GAIN", "-7.20 dB"), ("replaygain_album_gain", "+3.2 dB"),
        ("replaygain_track_peak", "0.9905"), ("REPLAYGAIN_ALBUM_PEAK", "1.25"),
    ]
    let expected = ReplayGainTags(trackGain: -7.2, albumGain: 3.2, trackPeak: 0.9905, albumPeak: 1.25)
    #expect(try readTags(id3(values)) == expected)
    #expect(try readTags(id3(values, version: 4, encoding: 3)) == expected)
    #expect(try readTags(id3(values, encoding: 1)) == expected)
    #expect(try readTags(flac(values.map { "\($0.0)=\($0.1)" })) == expected)
    #expect(try readTags(Data("RIFF".utf8)) == ReplayGainTags())
}

@Test func largeUnrelatedID3TextDoesNotHideGainButLargeDuplicatesRemainInvalid() throws {
    let trackGain = ("REPLAYGAIN_TRACK_GAIN", "-7 dB")
    let albumGain = ("replaygain_album_gain", "-3 dB")
    for (version, encoding): (UInt8, UInt8) in [(3, 0), (3, 1), (4, 3)] {
        let unrelated = ("CUSTOM_NOTES", String(repeating: "x", count: 600))
        let longDescription = (String(repeating: "X", count: 600), "Unrelated")
        let expected = ReplayGainTags(trackGain: -7, albumGain: -3)
        #expect(
            try readTags(id3([trackGain, unrelated, longDescription, albumGain], version: version, encoding: encoding))
                == expected)
        let duplicate = ("REPLAYGAIN_TRACK_GAIN", String(repeating: "1", count: 600))
        for sequence in [[trackGain, duplicate, albumGain], [duplicate, trackGain, albumGain]] {
            #expect(
                try readTags(id3(sequence, version: version, encoding: encoding))
                    == ReplayGainTags(albumGain: -3))
        }
    }
}

@Test func malformedAndAmbiguousMetadataCannotCauseGain() throws {
    let values = [
        ("replaygain_track_gain", "-10 dB"), ("REPLAYGAIN_TRACK_GAIN", "-5 dB"),
        ("replaygain_album_gain", "nan dB"), ("replaygain_track_peak", "-1"),
        ("replaygain_album_peak", "17"), ("other", "-2 dB"),
    ]
    #expect(try readTags(id3(values)) == ReplayGainTags())
    #expect(try readTags(flac(values.map { "\($0.0)=\($0.1)" })) == ReplayGainTags())
    // Once a field has been seen, another representation cannot make it valid.
    let malformed = ("replaygain_track_gain", "not a gain")
    let validGain = ("REPLAYGAIN_TRACK_GAIN", "-7 dB")
    for pair in [[malformed, validGain], [validGain, malformed]] {
        #expect(try readTags(id3(pair)) == ReplayGainTags())
        #expect(try readTags(flac(pair.map { "\($0.0)=\($0.1)" })) == ReplayGainTags())
    }
    let largeDuplicate = "replaygain_track_gain=" + String(repeating: "1", count: 200)
    #expect(try readTags(flac(["replaygain_track_gain=-7 dB", largeDuplicate])) == ReplayGainTags())
    for value in ["-7", "-7 dB extra", "-99 dB", "1e1 dB", "--7 dB", "0x1p3 dB", "-7,2 dB"] {
        #expect(try readTags(id3([("replaygain_track_gain", value)])) == ReplayGainTags())
    }
    let validID3 = id3([("replaygain_track_gain", "-7 dB")])
    let validFLAC = flac(["replaygain_track_gain=-7 dB"])
    for end in 0..<validID3.count {
        #expect(try readTags(Data(validID3.prefix(end))) == ReplayGainTags())
    }
    for end in 0..<validFLAC.count {
        #expect(try readTags(Data(validFLAC.prefix(end))) == ReplayGainTags())
    }
    var unsupported = validID3
    unsupported[5] = 0x80
    #expect(try readTags(unsupported) == ReplayGainTags())
    let huge = Data(Array("ID3".utf8) + [3, 0, 0] + [127, 127, 127, 127])
    #expect(try readTags(huge) == ReplayGainTags())
    var badCommentCount = validFLAC
    let countOffset = 46 + 4 + "Synthetic test".utf8.count
    badCommentCount.replaceSubrange(countOffset..<(countOffset + 4), with: [255, 255, 255, 255])
    #expect(try readTags(badCommentCount) == ReplayGainTags())
}

@Test func replayGainReaderRejectsLinksAndTruncatedMetadataAfterValidTags() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("fixture")
    let link = root.appendingPathComponent("link")
    try flac(["replaygain_track_gain=-7 dB"]).write(to: file)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(throws: CatalogError.invalidIndex) { try ReplayGainTags.read(from: link) }
    #expect(throws: CatalogError.invalidIndex) { try ReplayGainTags.read(from: root) }

    // A subsequent metadata block declares data past EOF; earlier gain values must not survive.
    var truncatedFLAC = flac(["replaygain_track_gain=-7 dB"])
    truncatedFLAC[42] = 4
    truncatedFLAC.append(contentsOf: [129, 0, 0, 255])
    #expect(try readTags(truncatedFLAC) == ReplayGainTags())

    var malformedID3 = id3([("replaygain_track_gain", "-7 dB")])
    malformedID3.append(0xff)
    let length = syncSafe32(malformedID3.count - 10)
    malformedID3.replaceSubrange(6..<10, with: length)
    #expect(try readTags(malformedID3) == ReplayGainTags())
}

@Test func replayGainRefreshKeepsCurrentRecordsAndPersonalReferences() throws {
    func fixture() -> Track {
        let id = UUID()
        return Track(
            id: id, fileName: "\(id).flac", title: "Synthetic", artist: "Test",
            album: "Test", duration: 5, format: "FLAC", byteCount: 100)
    }
    let old = fixture()
    let removed = fixture()
    var catalog = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([old, removed]))
    try catalog.createPlaylist(named: "Saved")
    try catalog.addTrack(old.id, to: catalog.playlists[0].id)
    try catalog.toggleFavorite(old.id)
    catalog.recordPlay(old.id)
    var queue = PlaybackQueue()
    queue.enqueue(old)
    let bookmark = PlaybackBookmark(queue: queue, position: 2)
    let tags = ReplayGainTags(trackGain: -4, trackPeak: 0.8)
    try catalog.remove(removed.id)
    catalog.applyReplayGainTags([old.id: tags, removed.id: tags])
    catalog.applyReplayGainTags([old.id: ReplayGainTags(trackGain: 3)])
    let reopened = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog))
    #expect(reopened.tracks.map(\.id) == [old.id])
    #expect(reopened.tracks.first?.replayGain == tags)
    #expect(
        reopened.favoriteIDs == [old.id] && reopened.playlists == catalog.playlists
            && reopened.history == catalog.history)
    let restored = try bookmark.restore(using: reopened.tracks)
    #expect(restored.queue.currentEntryID == queue.currentEntryID && restored.position == 2)
    #expect(restored.queue.current?.replayGain == tags)
}

@Test func audioDiagnosticsFormatOnlyReportedRatesAndPlayerAttenuation() {
    let locale = Locale(identifier: "en_US")
    #expect(AudioPropertyText.reportedName(nil) == "Unknown")
    #expect(AudioPropertyText.reportedName("  ") == "Unknown")
    #expect(AudioPropertyText.reportedName("AAC") == "AAC")
    #expect(AudioPropertyText.sampleRate(44_100, locale: locale) == "44,100 Hz")
    #expect(AudioPropertyText.sampleRate(96_000, locale: locale) == "96,000 Hz")
    #expect(AudioPropertyText.bitrate(705_600, locale: locale) == "705.6 kbit/s")
    #expect(AudioPropertyText.bitrate(640, locale: locale) == "640 bit/s")
    for missing: Double? in [nil, 0, -1, .nan, .infinity] {
        #expect(AudioPropertyText.sampleRate(missing, locale: locale) == "Unknown")
        #expect(AudioPropertyText.bitrate(missing, locale: locale) == "Unknown")
    }

    let tags = ReplayGainTags(albumGain: -6)
    #expect(AudioPropertyText.replayGain(mode: .direct, selection: .track, tags: tags) == "Bypassed")
    #expect(AudioPropertyText.replayGain(mode: .enhanced, selection: .off, tags: tags) == "Off")
    #expect(AudioPropertyText.replayGain(mode: .enhanced, selection: .album, tags: nil) == "Tags unavailable")
    #expect(AudioPropertyText.replayGain(mode: .enhanced, selection: .album, tags: .init()) == "No usable gain tag")
    #expect(
        AudioPropertyText.replayGain(mode: .enhanced, selection: .track, tags: tags, locale: locale)
            == "6 dB attenuation")
    #expect(
        AudioPropertyText.replayGain(mode: .enhanced, selection: .track, tags: .init(trackGain: 2))
            == "No attenuation")
    #expect(
        AudioPropertyText.replayGain(
            mode: .enhanced, selection: .track, tags: .init(trackGain: 2, trackPeak: 2),
            locale: locale) == "6 dB attenuation")
}

@Test func sourceDiagnosticsClassifyCodecNotContainerAndKeepLegacyImportsUnknown() throws {
    let id = UUID()
    func song(codec: String?, bitrate: Double? = nil) -> Track {
        Track(
            id: id, fileName: "\(id).m4a", title: "Fixture", artist: "Fixture", album: "Fixture",
            duration: 1, format: "M4A", byteCount: 32_000, sampleRate: 96_000, codec: codec, estimatedBitrate: bitrate)
    }
    for codec in ["Apple Lossless (ALAC)", "alac", "FLAC", "Linear PCM"] {
        #expect(song(codec: codec).sourceEncoding == .lossless)
    }
    #expect(song(codec: "AAC").sourceEncoding == .lossy)
    #expect(song(codec: "MP3").sourceEncoding == .lossy)
    #expect(song(codec: "unknown codec").sourceEncoding == nil)
    let legacy = song(codec: nil)
    #expect(legacy.sourceEncoding == nil)
    let decoded = try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode([legacy]))
    #expect(decoded.tracks.first?.estimatedBitrate == nil)
    #expect(song(codec: "AAC", bitrate: .nan).estimatedBitrate == nil)
    #expect(song(codec: "AAC", bitrate: 0).estimatedBitrate == nil)
    let known = song(codec: "AAC", bitrate: 128_000)
    var catalog = LibraryCatalog()
    try catalog.insert(known)
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog)).tracks == [known])
    var damaged = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(known)) as? [String: Any])
    damaged["estimatedBitrate"] = -500
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: [damaged]))
    }
}
