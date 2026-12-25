import Foundation

public enum SourceEncoding: String, Sendable {
    case lossless = "Lossless"
    case lossy = "Lossy"
}

extension Track {
    /// Only a reported audio codec classifies the source; neither its container nor output route does.
    public var sourceEncoding: SourceEncoding? {
        switch codec?.lowercased() {
        case "flac", "apple lossless (alac)", "alac", "linear pcm", "lpcm", "pcm": .lossless
        case "mp3", "aac": .lossy
        default: nil
        }
    }
}

public enum AudioPropertyText {
    public static func reportedName(_ name: String?) -> String {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return "Unknown" }
        return name
    }

    public static func sampleRate(_ hertz: Double?, locale: Locale = .current) -> String {
        guard let hertz, hertz.isFinite, hertz > 0 else { return "Unknown" }
        return "\(hertz.formatted(.number.precision(.fractionLength(0...2)).locale(locale))) Hz"
    }

    public static func bitrate(_ bitsPerSecond: Double?, locale: Locale = .current) -> String {
        guard let bitsPerSecond, bitsPerSecond.isFinite, bitsPerSecond > 0 else { return "Unknown" }
        let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4)).locale(locale)
        if bitsPerSecond < 1000 { return "\(bitsPerSecond.formatted(style)) bit/s" }
        return "\((bitsPerSecond / 1000).formatted(style)) kbit/s"
    }

    /// Describes the AVPlayer level selected for this track, not measured loudness or system volume.
    public static func replayGain(
        mode: PlaybackMode, selection: ReplayGainMode, tags: ReplayGainTags?, locale: Locale = .current
    ) -> String {
        guard mode == .enhanced else { return "Bypassed" }
        guard selection != .off else { return "Off" }
        guard let tags else { return "Tags unavailable" }
        guard tags.trackGain != nil || tags.albumGain != nil else { return "No usable gain tag" }
        let level = mode.volume(replayGain: selection, tags: tags)
        guard level < 1 else { return "No attenuation" }
        let decibels = -20 * log10(Double(level))
        guard decibels >= 0.1 else { return "<0.1 dB attenuation" }
        return "\(decibels.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) dB attenuation"
    }
}
