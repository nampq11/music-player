import Foundation
import Testing

@testable import PlayerCore

@Test func lyricsPreservePlainTextAndRecognizeUnicodeEncodings() throws {
    let text = "Mẫu kiểm thử\n\n測試 42"
    let encodings: [(String.Encoding, [UInt8])] = [
        (.utf8, []), (.utf8, [0xef, 0xbb, 0xbf]), (.utf16LittleEndian, [0xff, 0xfe]), (.utf16BigEndian, [0xfe, 0xff]),
    ]
    for (encoding, prefix) in encodings {
        let bytes =
            Data(prefix) + (try #require(text.replacingOccurrences(of: "\n", with: "\r\n").data(using: encoding)))
        let lyrics = try LyricsDocument(data: bytes)
        #expect(lyrics.untimedLines.joined(separator: "\n") == text)
        #expect(lyrics.timedLines.isEmpty && lyrics.activeRange(at: 0) == nil)
        #expect(lyrics.originalBytes == bytes)
    }
    for bytes: [UInt8] in [
        [0xff], [0xff, 0xfe, 0x41], [0xff, 0xfe, 0x00, 0xd8], [0xc3, 0x28], [0x41, 0x00], [0x01, 0x02, 0x03],
    ] {
        #expect(throws: LyricsError.unsupportedEncoding) { try LyricsDocument(data: Data(bytes)) }
    }
    #expect(throws: LyricsError.empty) { try LyricsDocument(text: "\n \t") }
    #expect(throws: LyricsError.empty) { try LyricsDocument(text: "[ar:Test]\n[00:01.00]\n[00:02]") }
}

@Test func lyricsSynchronizeAllTimedOccurrencesWithoutInferringUntimedText() throws {
    let lyrics = try LyricsDocument(
        text: """
            [ti:Fixture]
            [ar:Test]
            [00:04.500]Fourth sample
            [00:01.25][00:06.000]Repeated sample
            [00:02.2]Second sample
            [00:02.20]Simultaneous sample
            [00:03]
            [00:99.1]Malformed marker remains text
            Unscheduled sample
            [offset:250]
            """)
    #expect(lyrics.timedLines.map(\.milliseconds) == [1000, 1950, 1950, 2750, 4250, 5750])
    #expect(
        lyrics.timedLines.map(\.text) == [
            "Repeated sample", "Second sample", "Simultaneous sample", "", "Fourth sample", "Repeated sample",
        ])
    #expect(lyrics.untimedLines == ["[00:99.1]Malformed marker remains text", "Unscheduled sample"])
    #expect(lyrics.activeRange(at: .nan) == nil)
    #expect(lyrics.activeRange(at: .infinity) == nil)
    #expect(lyrics.activeRange(at: -1) == nil)
    #expect(lyrics.activeRange(at: 0.999) == nil)
    #expect(lyrics.activeRange(at: 1) == 0..<1)
    #expect(lyrics.activeRange(at: 1.95) == 1..<3)
    #expect(lyrics.activeRange(at: 2.75) == 3..<4)
    #expect(lyrics.activeRange(at: 5.75) == 5..<6)
    #expect(lyrics.activeRange(at: 99_999) == 5..<6)
    // Pausing preserves the highlighted range; seeking backwards and restarting require no saved state.
    #expect(lyrics.activeRange(at: 1.95) == 1..<3)
    #expect(lyrics.activeRange(at: 1.95) == 1..<3)
    #expect(lyrics.activeRange(at: 0) == nil)
    let delayed = try LyricsDocument(text: "[00:01]Sample\n[offset:-200]")
    #expect(delayed.activeRange(at: 1.199) == nil && delayed.activeRange(at: 1.2) == 0..<1)
    let early = try LyricsDocument(text: "[00:00.1]Sample\n[offset:1000]")
    #expect(early.activeRange(at: 0) == 0..<1)
}

@Test func timedLyricSeekTargetsUseSuppliedAdjustedTimesAndRespectBoundaries() throws {
    let document = try LyricsDocument(
        text: """
            [00:00.100]Before start
            [00:01.250][00:04.500]Repeated fixture
            [00:02.000]
            [00:02.500]\t
            [00:20]After end
            [00:99]Malformed fixture
            Untimed fixture
            [offset:250]
            """)
    let lines = document.timedLines
    #expect(lines.map(\.milliseconds) == [-150, 1000, 1750, 2250, 4250, 19_750])
    #expect(lines.map(\.hasDisplayText) == [true, true, false, false, true, true])
    #expect(lines.map { $0.seekPosition(in: 10) } == [0, 1, nil, nil, 4.25, 10])
    // Blank and whitespace-only boundaries still end the preceding highlight at their supplied times.
    #expect(document.activeRange(at: 1.75) == 2..<3)
    #expect(document.activeRange(at: 2.25) == 3..<4)
    #expect(document.untimedLines == ["[00:99]Malformed fixture", "Untimed fixture"])
    #expect(document.activeRange(at: try #require(lines[0].seekPosition(in: 10))) == 0..<1)
    #expect(document.activeRange(at: try #require(lines[4].seekPosition(in: 10))) == 4..<5)
    // The highlight follows the clamped playhead, not an unreachable line past the audio's end.
    #expect(document.activeRange(at: try #require(lines[5].seekPosition(in: 10))) == 4..<5)
    for duration in [0, -1, .nan, .infinity] {
        #expect(lines.allSatisfy { $0.seekPosition(in: duration) == nil })
    }
}

@Test func lyricsRejectLimitsAndMalformedTimeIsNeverTreatedAsValid() throws {
    #expect(throws: LyricsError.tooLarge) {
        try LyricsDocument(text: String(repeating: "x", count: LyricsDocument.maxBytes + 1))
    }
    #expect(throws: LyricsError.tooLarge) {
        try LyricsDocument(text: String(repeating: "x\n", count: 4096))
    }
    #expect(throws: LyricsError.tooLarge) {
        try LyricsDocument(text: String(repeating: "[0:1]", count: 8193) + "Limit")
    }
    let malformed = "[00:60]x\n[00:01.0000]y\n[00000:01]z\n[-01:02]a\n[00:+01]b\n[00:01.]c\n[00:１]d"
    let plain = try LyricsDocument(text: malformed)
    #expect(plain.timedLines.isEmpty && plain.untimedLines.joined(separator: "\n") == malformed)
    let valid = try LyricsDocument(text: "  [1:02.1]Sample\n[1:02.01]Earlier")
    #expect(valid.timedLines.map(\.milliseconds) == [62_010, 62_100])
}

@Test func lyricsBoundExpandedDisplayTextBeforeRepeatingTimestampRows() throws {
    let overlong = String(repeating: "x", count: 8 * 1024 + 1)
    #expect(throws: LyricsError.tooLarge) { try LyricsDocument(text: overlong) }
    #expect(throws: LyricsError.tooLarge) { try LyricsDocument(text: "[00:01]" + overlong) }

    let row = String(repeating: "x", count: 8 * 1024)
    let boundary = String(repeating: "[00:01]", count: 128) + row
    let allowed = try LyricsDocument(text: boundary)
    #expect(allowed.timedLines.count == 128)
    #expect(allowed.timedLines.reduce(0) { $0 + $1.text.utf8.count } == 1024 * 1024)
    // Both inputs are far below the input and timestamp-count limits. Only the expanded text differs.
    #expect(boundary.utf8.count < LyricsDocument.maxBytes)
    #expect(throws: LyricsError.tooLarge) {
        try LyricsDocument(text: String(repeating: "[00:01]", count: 129) + row)
    }
}

@Test func lyricsSidecarsRoundTripReplaceAndDeleteOnlyTheirOwnedCopies() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try LibraryStorage(at: root.appendingPathComponent("Library"))
    let id = UUID()
    let original = root.appendingPathComponent("Source.wav")
    let originalBytes = Data([1, 2, 3, 4])
    try originalBytes.write(to: original)
    _ = try storage.copyOriginal(at: original, to: id, fileExtension: "wav")
    let track = Track(
        id: id, fileName: "\(id).wav", title: "Fixture", artist: "Test", album: "Test",
        duration: 1, format: "WAV", byteCount: 4)
    #expect(try storage.loadLyrics(for: id) == nil)
    let selected = root.appendingPathComponent("Selected.lrc")
    let bytes = Data("[00:00.1]Fixture 42".utf8)
    try bytes.write(to: selected)
    let document = try LibraryStorage.readLyrics(at: selected)
    try storage.saveLyrics(document, for: id)
    #expect(try Data(contentsOf: storage.lyricsURL(for: id)) == bytes)
    #expect(try LibraryStorage(at: storage.root).loadLyrics(for: id) == document)
    let replacement = try LyricsDocument(text: "Replacement sample")
    try storage.saveLyrics(replacement, for: id)
    #expect(try storage.loadLyrics(for: id) == replacement)
    let invalid = root.appendingPathComponent("Invalid.lrc")
    try Data().write(to: invalid)
    #expect(throws: LyricsError.empty) { try LibraryStorage.readLyrics(at: invalid) }
    #expect(try storage.loadLyrics(for: id) == replacement)
    let other = UUID()
    try storage.saveLyrics(document, for: other)
    try storage.removeLyrics(for: id)
    #expect(try storage.loadLyrics(for: id) == nil)
    try storage.saveLyrics(replacement, for: id)
    try storage.discard(track)
    #expect(try storage.loadLyrics(for: id) == nil)
    #expect(try storage.loadLyrics(for: other) == document)
    #expect(try Data(contentsOf: selected) == bytes)
    #expect(try Data(contentsOf: original) == originalBytes)
}

@Test func lyricsStorageRejectsSymlinksAndOversizedInputsAndLeavesOriginalsIntact() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    let storage = try LibraryStorage(at: root.appendingPathComponent("Library"))
    let id = UUID()
    let source = root.appendingPathComponent("Source.lrc")
    let document = try LyricsDocument(text: "Outside fixture")
    try document.originalBytes.write(to: source)
    try storage.saveLyrics(document, for: id)
    let sidecar = storage.lyricsURL(for: id)
    try manager.removeItem(at: sidecar)
    try manager.createSymbolicLink(at: sidecar, withDestinationURL: source)
    #expect(throws: LyricsError.unsafeFile) { try storage.loadLyrics(for: id) }
    #expect(throws: LyricsError.unsafeFile) { try storage.saveLyrics(document, for: id) }
    #expect(throws: LyricsError.unsafeFile) { try storage.removeLyrics(for: id) }
    #expect(throws: LyricsError.unsafeFile) { try LibraryStorage.readLyrics(at: sidecar) }
    #expect(try Data(contentsOf: source) == document.originalBytes)
    try manager.removeItem(at: storage.lyricsDirectory)
    try manager.createSymbolicLink(at: storage.lyricsDirectory, withDestinationURL: root)
    #expect(throws: LyricsError.unsafeFile) { try storage.loadLyrics(for: id) }
    #expect(throws: LyricsError.unsafeFile) { try storage.saveLyrics(document, for: id) }
    #expect(throws: LyricsError.unsafeFile) { try storage.removeLyrics(for: id) }
    #expect(try Data(contentsOf: source) == document.originalBytes)

    let large = root.appendingPathComponent("Large.lrc")
    try Data(repeating: 0x61, count: LyricsDocument.maxBytes + 1).write(to: large)
    #expect(throws: LyricsError.tooLarge) { try LibraryStorage.readLyrics(at: large) }
}

@Test func lyricsRemovalStillRunsAfterAnUnremovableArtworkPath() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    let storage = try LibraryStorage(at: root.appendingPathComponent("Library"))
    let id = UUID()
    let track = Track(
        id: id, fileName: "\(id).wav", title: "Fixture", artist: "Test", album: "Test",
        duration: 1, format: "WAV", byteCount: 4)
    let source = root.appendingPathComponent("Source.txt")
    try Data("Fixture outside storage".utf8).write(to: source)
    try manager.createSymbolicLink(at: storage.artworkURL(for: id), withDestinationURL: source)
    try storage.saveLyrics(LyricsDocument(text: "Fixture text"), for: id)
    #expect(throws: CatalogError.invalidIndex) { try storage.discard(track) }
    #expect(try storage.loadLyrics(for: id) == nil)
    #expect(try Data(contentsOf: source) == Data("Fixture outside storage".utf8))
}
