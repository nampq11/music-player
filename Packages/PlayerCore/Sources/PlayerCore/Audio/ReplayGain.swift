import Foundation

public enum PlaybackMode: String, CaseIterable, Sendable {
    case direct, enhanced

    private static let preferenceKey = "playbackMode"

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        if let stored = defaults.object(forKey: preferenceKey) {
            return (stored as? String).flatMap(Self.init(rawValue:)) ?? .direct
        }
        // A previous explicit ReplayGain selection was already consent to attenuation.
        // Record the mode once so a later saved gain cannot implicitly enable processing.
        let mode: Self = ReplayGainMode.load(from: defaults) == .off ? .direct : .enhanced
        mode.save(to: defaults)
        return mode
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }

    /// Optional processing has one gate, irrespective of the saved ReplayGain selection.
    public func volume(replayGain: ReplayGainMode, tags: ReplayGainTags?) -> Float {
        self == .direct ? 1 : replayGain.volume(for: tags)
    }
}

public enum ReplayGainMode: String, CaseIterable, Sendable {
    case off, track, album

    private static let preferenceKey = "replayGainMode"

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .off
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }

    /// AVPlayer's documented unity is 1.0. Never boost, including when tags request a positive gain.
    public func volume(for tags: ReplayGainTags?) -> Float {
        guard self != .off, let tags else { return 1 }
        let useAlbum = self == .album ? tags.albumGain != nil : tags.trackGain == nil
        guard let gain = useAlbum ? tags.albumGain : tags.trackGain else { return 1 }
        let peak =
            useAlbum
            ? max(tags.albumPeak ?? 0, tags.trackPeak ?? 0)
            : tags.trackPeak ?? tags.albumPeak ?? 0
        let level = Float(min(1, pow(10, gain / 20), peak > 1 ? 1 / peak : 1))
        // Conversion to AVPlayer's Float must not round above a sample-peak limit.
        return peak > 1 && Double(level) * peak > 1 ? level.nextDown : level
    }
}

/// A present record means the local header was inspected, even when no supported tags were found.
public struct ReplayGainTags: Codable, Equatable, Sendable {
    public let trackGain: Double?
    public let albumGain: Double?
    public let trackPeak: Double?
    public let albumPeak: Double?

    public init(
        trackGain: Double? = nil, albumGain: Double? = nil,
        trackPeak: Double? = nil, albumPeak: Double? = nil
    ) {
        self.trackGain = Self.valid(trackGain, in: -40...40)
        self.albumGain = Self.valid(albumGain, in: -40...40)
        self.trackPeak = Self.valid(trackPeak, in: 0...16)
        self.albumPeak = Self.valid(albumPeak, in: 0...16)
    }

    private enum CodingKeys: String, CodingKey { case trackGain, albumGain, trackPeak, albumPeak }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            trackGain: try? values.decode(Double.self, forKey: .trackGain),
            albumGain: try? values.decode(Double.self, forKey: .albumGain),
            trackPeak: try? values.decode(Double.self, forKey: .trackPeak),
            albumPeak: try? values.decode(Double.self, forKey: .albumPeak))
    }

    private static func valid(_ value: Double?, in range: ClosedRange<Double>) -> Double? {
        value.flatMap { $0.isFinite && range.contains($0) ? $0 : nil }
    }

    private enum Field: String {
        case trackGain = "replaygain_track_gain"
        case albumGain = "replaygain_album_gain"
        case trackPeak = "replaygain_track_peak"
        case albumPeak = "replaygain_album_peak"

        func parse(_ string: String) -> Double? {
            guard string.utf8.prefix(65).count <= 64 else { return nil }
            var value = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if self == .trackGain || self == .albumGain {
                guard value.lowercased().hasSuffix(" db") else { return nil }
                value = String(value.dropLast(3))
            }
            guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) || [43, 45, 46].contains($0) }) else {
                return nil
            }
            return Double(value)
        }
    }

    /// Do not guess which duplicate field is correct. Ambiguous fields have no effect.
    private struct Fields {
        private enum Value {
            case parsed(Double)
            case invalid
        }

        private var values: [Field: Value] = [:]

        mutating func add(_ key: Substring, value: Substring?) {
            guard let field = Field(rawValue: key.lowercased()) else { return }
            if values[field] == nil, let number = value.flatMap({ field.parse(String($0)) }) {
                values[field] = .parsed(number)
            } else {
                values[field] = .invalid
            }
        }

        var tags: ReplayGainTags {
            ReplayGainTags(
                trackGain: number(.trackGain), albumGain: number(.albumGain),
                trackPeak: number(.trackPeak), albumPeak: number(.albumPeak))
        }

        private func number(_ field: Field) -> Double? {
            guard case .parsed(let number)? = values[field] else { return nil }
            return number
        }
    }

    /// Read only an app-owned regular file's bounded metadata headers. No decoding or writing.
    /// Supports plain ID3v2.3/2.4 TXXX and native FLAC Vorbis comments.
    public static func read(from url: URL) throws -> ReplayGainTags {
        guard url.isFileURL else { throw CatalogError.invalidIndex }
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true, let fileSize = properties.fileSize
        else {
            throw CatalogError.invalidIndex
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = [UInt8](try handle.read(upToCount: 10) ?? Data())
        if header.starts(with: "ID3".utf8) {
            return try readID3(header, handle: handle)
        }
        if header.starts(with: "fLaC".utf8) {
            return try readFLAC(handle, fileSize: fileSize)
        }
        return ReplayGainTags()
    }

    private static let maxTagBytes = 4 * 1024 * 1024

    private static func readID3(_ header: [UInt8], handle: FileHandle) throws -> ReplayGainTags {
        // Unsupported unsynchronization, extension, compression/encryption, footer or ID3 versions
        // are ignored rather than guessing at their representations.
        guard header.count == 10, [3, 4].contains(header[3]), header[5] == 0,
            let size = syncSafe(header[6..<10]), size <= maxTagBytes,
            let body = try handle.read(upToCount: size), body.count == size
        else { return ReplayGainTags() }
        let bytes = [UInt8](body)
        var fields = Fields()
        var offset = 0
        var frameCount = 0
        // Every frame consumes a nonzero payload plus a 10-byte header.
        while bytes.count - offset >= 10 {
            frameCount += 1
            guard frameCount <= 10_000 else { return ReplayGainTags() }
            let id = bytes[offset..<(offset + 4)]
            if id.allSatisfy({ $0 == 0 }) { break }
            guard id.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else {
                return ReplayGainTags()
            }
            let sizeBytes = bytes[(offset + 4)..<(offset + 8)]
            let size = header[3] == 4 ? syncSafe(sizeBytes) : bigEndian(sizeBytes)
            let flags = bytes[(offset + 8)..<(offset + 10)]
            offset += 10
            guard let size, size > 0, size <= bytes.count - offset else { return ReplayGainTags() }
            if id.elementsEqual("TXXX".utf8) {
                guard flags.allSatisfy({ $0 == 0 }),
                    addUserText(bytes[offset..<(offset + size)], to: &fields)
                else { return ReplayGainTags() }
            }
            offset += size
        }
        // A short final fragment is valid only as padding, not a truncated frame.
        return bytes[offset...].allSatisfy { $0 == 0 } ? fields.tags : ReplayGainTags()
    }

    private static func addUserText(_ frame: ArraySlice<UInt8>, to fields: inout Fields) -> Bool {
        guard let code = frame.first else { return false }
        let encoding: String.Encoding
        switch code {
        case 0: encoding = .isoLatin1
        case 1:
            guard frame.dropFirst().starts(with: [255, 254]) || frame.dropFirst().starts(with: [254, 255]) else {
                return false
            }
            encoding = .utf16
        case 2: encoding = .utf16BigEndian
        case 3: encoding = .utf8
        default: return false
        }
        if frame.count > 512 {
            // A TXXX description identifies the numeric field. Inspect only its bounded prefix:
            // unrelated user text may be large, but an oversized ReplayGain field still invalidates a duplicate.
            let prefix = frame.dropFirst().prefix(512)
            let terminator: Int?
            if code == 0 || code == 3 {
                terminator = prefix.firstIndex(of: 0)
            } else {
                terminator = stride(from: prefix.startIndex, to: prefix.endIndex - 1, by: 2)
                    .first { prefix[$0] == 0 && prefix[$0 + 1] == 0 }
            }
            // A description this long cannot be one of the supported ReplayGain field names.
            guard let terminator else { return true }
            guard let key = String(bytes: prefix[..<terminator], encoding: encoding) else { return false }
            fields.add(key[...], value: nil)
            return true
        }
        guard let text = String(bytes: frame.dropFirst(), encoding: encoding) else { return false }
        let parts = text.split(separator: "\0", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        // A final terminator is harmless; multiple nonempty values are ambiguous for a numeric tag.
        let single = parts.count == 2 || (parts.count == 3 && parts[2].isEmpty)
        fields.add(parts[0], value: single ? parts[1].drop(while: { $0 == "\u{feff}" }) : nil)
        return true
    }

    private static func syncSafe(_ bytes: ArraySlice<UInt8>) -> Int? {
        guard bytes.allSatisfy({ $0 < 128 }) else { return nil }
        return bytes.reduce(0) { ($0 << 7) | Int($1) }
    }

    private static func bigEndian(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    private static func readFLAC(_ handle: FileHandle, fileSize: Int) throws -> ReplayGainTags {
        // Skip cover/padding data without materializing it. Bound the header count and total seek distance.
        var offset = 4
        var tags: ReplayGainTags?
        for index in 0..<256 {
            try handle.seek(toOffset: UInt64(offset))
            guard let data = try handle.read(upToCount: 4), data.count == 4 else { return ReplayGainTags() }
            let header = [UInt8](data)
            let type = header[0] & 127
            let size = bigEndian(header[1..<4])
            offset += 4 + size
            guard offset <= min(fileSize, 64 * 1024 * 1024), type != 127,
                index == 0 ? (type == 0 && size == 34) : type != 0
            else { return ReplayGainTags() }
            if type == 4 {
                guard tags == nil, size <= maxTagBytes,
                    let body = try handle.read(upToCount: size), body.count == size
                else { return ReplayGainTags() }
                tags = parseComments([UInt8](body))
            }
            if header[0] & 128 != 0 { return tags ?? ReplayGainTags() }
        }
        return ReplayGainTags()
    }

    private static func parseComments(_ bytes: [UInt8]) -> ReplayGainTags {
        var offset = 0
        func nextLength() -> Int? {
            guard bytes.count - offset >= 4 else { return nil }
            let value = bytes[offset..<(offset + 4)].reversed().reduce(0) { ($0 << 8) | Int($1) }
            offset += 4
            return value
        }
        guard let vendor = nextLength(), vendor <= bytes.count - offset else { return ReplayGainTags() }
        offset += vendor
        guard let count = nextLength(), count <= (bytes.count - offset) / 4, count <= 10_000 else {
            return ReplayGainTags()
        }
        var fields = Fields()
        for _ in 0..<count {
            guard let size = nextLength(), size <= bytes.count - offset else { return ReplayGainTags() }
            let comment = bytes[offset..<(offset + size)]
            if let separator = comment.prefix(65).firstIndex(of: 61),
                let key = String(bytes: comment[..<separator], encoding: .utf8)
            {
                let text =
                    size <= 128
                    ? String(bytes: comment[(separator + 1)...], encoding: .utf8)
                    : nil
                fields.add(key[...], value: text.map { $0[...] })
            }
            offset += size
        }
        return offset == bytes.count ? fields.tags : ReplayGainTags()
    }
}
