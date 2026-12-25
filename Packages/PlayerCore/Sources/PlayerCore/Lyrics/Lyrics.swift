import Foundation

public enum LyricsError: LocalizedError, Equatable {
    case empty, unsupportedEncoding, tooLarge, unsafeFile, unsupportedFile

    public var errorDescription: String? {
        switch self {
        case .empty: "This file contains no lyric text."
        case .unsupportedEncoding: "Use a UTF-8 or BOM-marked UTF-16 lyric file."
        case .tooLarge:
            "Lyrics exceed 256 KiB input, 8 KiB per line, 4,096 lines, 8,192 timestamps or 1 MiB of displayed text."
        case .unsupportedFile: "Choose a local .lrc lyric file."
        case .unsafeFile: "This lyric file is not a readable regular local file."
        }
    }
}

/// The only timing information used is explicitly present in the supplied text.
public struct LyricsDocument: Equatable, Sendable {
    public struct TimedLine: Equatable, Sendable {
        public let milliseconds: Int
        public let text: String
        /// Whitespace-only cues mark silence without presenting an actionable line.
        public let hasDisplayText: Bool

        /// Use the supplied, offset-adjusted time; empty boundaries are not seek actions.
        public func seekPosition(in duration: Double) -> Double? {
            guard duration.isFinite, duration > 0, hasDisplayText else { return nil }
            return max(0, min(Double(milliseconds) / 1000, duration))
        }
    }

    public static let maxBytes = 256 * 1024
    private static let maxLines = 4096
    private static let maxCues = 8192
    private static let maxLineBytes = 8 * 1024
    private static let maxDisplayedBytes = 1024 * 1024
    let originalBytes: Data
    public let timedLines: [TimedLine]
    public let untimedLines: [String]

    public init(text: String) throws {
        guard text.utf8.prefix(Self.maxBytes + 1).count <= Self.maxBytes else { throw LyricsError.tooLarge }
        try self.init(data: Data(text.utf8))
    }

    public init(data: Data) throws {
        guard data.count <= Self.maxBytes else { throw LyricsError.tooLarge }
        let text = try Self.decode(data)
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard lines.count <= Self.maxLines else { throw LyricsError.tooLarge }
        var offset = 0
        var displayedBytes = 0
        var cues: [TimedLine] = []
        var plain: [String] = []
        let hasText: (String) -> Bool = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for line in lines {
            if let tag = Self.header(line) {
                if tag.key == "offset", let value = Int(tag.value), (-86_400_000...86_400_000).contains(value) {
                    // Positive LRC offsets advance the corresponding line; negative offsets delay it.
                    offset = value
                }
                continue
            }
            var remainder = line.drop(while: { $0 == " " || $0 == "\t" })
            var times: [Int] = []
            while remainder.first == "[", let end = remainder.firstIndex(of: "]"),
                let milliseconds = Self.timestamp(remainder[remainder.index(after: remainder.startIndex)..<end])
            {
                guard cues.count + times.count < Self.maxCues else { throw LyricsError.tooLarge }
                times.append(milliseconds)
                remainder = remainder[remainder.index(after: end)...]
            }
            // Repeated timestamps expand one source line into many rendered rows.
            // Bound both one row and total display text before copying the cues.
            let byteCount = times.isEmpty ? line.utf8.count : remainder.utf8.count
            let count = max(1, times.count)
            guard byteCount <= Self.maxLineBytes,
                byteCount * count <= Self.maxDisplayedBytes - displayedBytes
            else { throw LyricsError.tooLarge }
            displayedBytes += byteCount * count
            if times.isEmpty {
                plain.append(line)
            } else {
                let words = String(remainder)
                let hasDisplayText = hasText(words)
                cues.append(
                    contentsOf: times.map {
                        TimedLine(milliseconds: $0, text: words, hasDisplayText: hasDisplayText)
                    })
            }
        }
        let hasTimedText = cues.contains(where: \.hasDisplayText)
        let hasUntimedText = plain.contains(where: hasText)
        guard hasTimedText || hasUntimedText else { throw LyricsError.empty }
        originalBytes = data
        // A file containing only empty timestamp markers has no synchronized lyric text.
        // Otherwise retain blank timed boundaries; Swift's stable sort keeps simultaneous cues in file order.
        timedLines =
            hasTimedText
            ? cues.sorted { $0.milliseconds < $1.milliseconds }
                .map {
                    TimedLine(milliseconds: $0.milliseconds - offset, text: $0.text, hasDisplayText: $0.hasDisplayText)
                }
            : []
        // Keep untimed text without guessing where in the recording it belongs.
        untimedLines = hasUntimedText ? plain : []
    }

    /// All lines at the latest elapsed timestamp, including simultaneous lines and explicit empty boundaries.
    public func activeRange(at seconds: Double) -> Range<Int>? {
        guard seconds.isFinite, seconds >= 0, !timedLines.isEmpty else { return nil }
        var low = 0
        var high = timedLines.count
        while low < high {
            let mid = low + (high - low) / 2
            if Double(timedLines[mid].milliseconds) / 1000 <= seconds {
                low = mid + 1
            } else {
                high = mid
            }
        }
        guard low > 0 else { return nil }
        let end = low
        let time = timedLines[end - 1].milliseconds
        low = 0
        high = end - 1
        while low < high {
            let mid = low + (high - low) / 2
            if timedLines[mid].milliseconds < time { low = mid + 1 } else { high = mid }
        }
        return low..<end
    }

    private static func decode(_ data: Data) throws -> String {
        let bytes: Data
        let encoding: String.Encoding
        if data.starts(with: [0xff, 0xfe]) {
            (bytes, encoding) = (data.dropFirst(2), .utf16LittleEndian)
        } else if data.starts(with: [0xfe, 0xff]) {
            (bytes, encoding) = (data.dropFirst(2), .utf16BigEndian)
        } else if data.starts(with: [0xef, 0xbb, 0xbf]) {
            (bytes, encoding) = (data.dropFirst(3), .utf8)
        } else {
            (bytes, encoding) = (data, .utf8)
        }
        guard encoding == .utf8 || bytes.count.isMultiple(of: 2),
            let text = String(data: bytes, encoding: encoding),
            !text.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .control && $0 != "\n" && $0 != "\r" && $0 != "\t"
            })
        else { throw LyricsError.unsupportedEncoding }
        return text
    }

    private static func header(_ line: String) -> (key: String, value: String)? {
        let tag = line.trimmingCharacters(in: .whitespaces)
        guard tag.first == "[", tag.last == "]" else { return nil }
        let parts = tag.dropFirst().dropLast().split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].contains("]") else { return nil }
        let key = parts[0].lowercased()
        guard ["ar", "al", "ti", "au", "by", "re", "ve", "length", "offset"].contains(key) else { return nil }
        return (key, parts[1].trimmingCharacters(in: .whitespaces))
    }

    private static func timestamp(_ value: Substring) -> Int? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minute = number(parts[0], maxDigits: 4) else { return nil }
        let seconds = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(seconds.count), let second = number(seconds[0], maxDigits: 2), second < 60 else {
            return nil
        }
        var milliseconds = 0
        if seconds.count == 2 {
            let fraction = seconds[1]
            guard let digits = number(fraction, maxDigits: 3) else { return nil }
            milliseconds = digits * [100, 10, 1][fraction.utf8.count - 1]
        }
        return (minute * 60 + second) * 1000 + milliseconds
    }

    private static func number(_ text: Substring, maxDigits: Int) -> Int? {
        guard (1...maxDigits).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }) else {
            return nil
        }
        return Int(text)
    }
}
