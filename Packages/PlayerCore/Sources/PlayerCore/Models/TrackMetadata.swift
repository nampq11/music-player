import Foundation

/// Descriptive values only. Identifiers and audio properties are never editable.
public enum MetadataField: String, CaseIterable, Codable, Identifiable, Sendable {
    case title, artist, album, genre, releaseYear
    case composer, songwriter, performer, producer, label, copyright, bpm, musicalKey

    public var id: Self { self }

    public static let creditFields: [Self] = [
        .composer, .songwriter, .performer, .producer, .label, .copyright, .bpm, .musicalKey,
    ]

    public var labelText: String {
        switch self {
        case .releaseYear: "Release Year"
        case .songwriter: "Songwriter / Lyricist"
        case .bpm: "BPM"
        case .musicalKey: "Musical Key"
        default: rawValue.capitalized
        }
    }

    public func normalized(_ raw: String) -> String? {
        guard raw.utf8.prefix(4097).count <= 4096,
            raw.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1024 else { return nil }
        switch self {
        case .genre:
            return DescriptiveTags.genreName(text)
        case .releaseYear:
            guard text.utf8.count == 4, text.utf8.allSatisfy({ (48...57).contains($0) }),
                let year = Int(text), (1000...9999).contains(year)
            else { return nil }
            return text
        case .bpm:
            guard text.utf8.count <= 16, text.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
                let number = Double(text), number.isFinite, (1...1000).contains(number)
            else { return nil }
            return text
        case .musicalKey:
            return text.utf8.count <= 64 ? text : nil
        default:
            return text
        }
    }
}

/// A bounded set of explicitly supplied values. A missing override means use the imported value.
public struct MetadataValues: Codable, Equatable, Sendable {
    private var values: [MetadataField: String]

    public init(_ fields: [MetadataField: String] = [:]) throws {
        var normalized: [MetadataField: String] = [:]
        for (field, value) in fields {
            guard let valid = field.normalized(value) else { throw CatalogError.invalidMetadata }
            normalized[field] = valid
        }
        values = normalized
    }

    public subscript(field: MetadataField) -> String? { values[field] }
    public var isEmpty: Bool { values.isEmpty }
    var containsOnlyCredits: Bool { values.keys.allSatisfy(MetadataField.creditFields.contains) }
    var utf8Bytes: Int { values.values.reduce(0) { $0 + $1.utf8.count } }

    func fillingMissing(from other: Self) -> Self {
        var result = self
        result.values.merge(other.values) { existing, _ in existing }
        return result
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: String].self)
        guard raw.count <= MetadataField.allCases.count else { throw CatalogError.invalidMetadata }
        var typed: [MetadataField: String] = [:]
        for (key, value) in raw {
            guard let field = MetadataField(rawValue: key) else { throw CatalogError.invalidMetadata }
            typed[field] = value
        }
        try self.init(typed)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }
}
