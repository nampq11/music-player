import Foundation

/// Nil on the track means uninspected; an empty record means no supported descriptive tags were found.
public struct DescriptiveTags: Codable, Equatable, Sendable {
    public let genre: String?
    public let releaseYear: Int?

    public init(genre: String? = nil, releaseYear: Int? = nil) {
        self.genre = genre.flatMap(Self.genreName)
        self.releaseYear = releaseYear.flatMap { (1000...9999).contains($0) ? $0 : nil }
    }

    func fillingMissing(from other: Self) -> Self {
        Self(genre: genre ?? other.genre, releaseYear: releaseYear ?? other.releaseYear)
    }

    private enum CodingKeys: String, CodingKey { case genre, releaseYear }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            genre: try? fields.decode(String.self, forKey: .genre),
            releaseYear: try? fields.decode(Int.self, forKey: .releaseYear))
    }

    public static func genreName(_ raw: String) -> String? {
        guard raw.utf8.prefix(513).count <= 512, raw.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // A numeric ID3 genre is an index, not the genre's display name.
        guard !value.isEmpty, value.count <= 128, value.contains(where: \.isLetter),
            value.first != "(" || value.dropFirst().first?.isNumber != true
        else { return nil }
        return value
    }

    /// Read only unambiguous year, year-month, date or ISO timestamp release tags; never infer from filenames.
    public static func year(from raw: String) -> Int? {
        guard raw.utf8.prefix(65).count <= 64 else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Array(text.utf8)
        guard bytes.count >= 4,
            bytes.prefix(4).allSatisfy({ (48...57).contains($0) }),
            let year = Int(text.prefix(4)), (1000...9999).contains(year)
        else { return nil }
        if bytes.count == 4 { return year }
        guard bytes.count == 7 || bytes.count >= 10, bytes[4] == 45,
            bytes[5...6].allSatisfy({ (48...57).contains($0) }),
            let month = Int(String(decoding: bytes[5...6], as: UTF8.self)), (1...12).contains(month)
        else { return nil }
        if bytes.count == 7 { return year }
        guard bytes[7] == 45, bytes[8...9].allSatisfy({ (48...57).contains($0) }),
            let day = Int(String(decoding: bytes[8...9], as: UTF8.self))
        else { return nil }
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...days[month - 1]).contains(day) else { return nil }
        if bytes.count > 10 {
            // Foundation's ISO8601DateFormatter also accepts impossible dates and trailing junk.
            let clock = String(decoding: bytes.dropFirst(10), as: UTF8.self)
            let format =
                #"^T(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9](?:[.][0-9]{1,9})?)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])?$"#
            guard clock.range(of: format, options: .regularExpression) != nil else { return nil }
        }
        return year
    }
}
