import Foundation

/// Only the newest, still-recordable play can accept its cumulative media-clock checkpoint.
public struct ListeningProgress: Codable, Sendable {
    public let eventID: UUID
    public let days: [Int: Double]

    public init(eventID: UUID, days: [Int: Double]) {
        self.eventID = eventID
        self.days = days
    }

    static func validDays(_ days: [Int: Double]) -> Bool {
        days.count <= 3_660
            && days.allSatisfy { day, seconds in
                (-719_162...2_932_896).contains(day) && seconds.isFinite && (0...172_800).contains(seconds)
            }
    }
}

extension LibraryStorage {
    private var listeningProgressURL: URL { root.appendingPathComponent("listening-progress.json") }

    func loadListeningProgress() -> ListeningProgress? {
        let file = listeningProgressURL
        guard let attrs = try? file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
            attrs.isRegularFile == true, attrs.isSymbolicLink == false,
            let bytes = attrs.fileSize, bytes <= 256 * 1024, let data = try? Data(contentsOf: file),
            data.count <= 256 * 1024, let update = try? JSONDecoder().decode(ListeningProgress.self, from: data),
            ListeningProgress.validDays(update.days)
        else { return nil }
        return update
    }

    public func saveListeningProgress(_ update: ListeningProgress) throws {
        guard ListeningProgress.validDays(update.days) else { throw CatalogError.invalidIndex }
        try Self.requireDirectory(root)
        _ = try Self.regularFilePresent(listeningProgressURL)
        try JSONEncoder().encode(update).write(to: listeningProgressURL, options: .atomic)
    }

    /// Persist the old snapshot before scrubbing its sidecar, so a replacement failure cannot lose prior progress.
    public func saveRemovingListening(_ updated: LibraryCatalog, replacing previous: LibraryCatalog) throws {
        if try Self.regularFilePresent(listeningProgressURL) {
            try save(previous, replacing: previous)
            try discardListeningProgress()
        }
        try save(updated, replacing: previous)
    }

    /// Privacy removal must not leave an orphaned checkpoint containing the dates the user erased.
    public func discardListeningProgress() throws {
        try Self.requireDirectory(root)
        try Self.removeRegularFileIfPresent(listeningProgressURL)
    }
}
