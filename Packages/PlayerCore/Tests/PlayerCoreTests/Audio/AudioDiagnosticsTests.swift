import Foundation
import Testing

@testable import PlayerCore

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
