import AVFoundation
import Foundation
import PlayerCore

/// The sidecar takes precedence only for its own track; an invalid sidecar can be removed or replaced.
enum LocalLyrics: Sendable {
    case imported(LyricsDocument)
    case embedded(LyricsDocument)
    case unavailable
    case invalidFile(String)
    case unreadable(String)

    var hasImportedFile: Bool {
        switch self {
        case .imported, .invalidFile: true
        default: false
        }
    }

    @concurrent
    static func load(for track: Track, from storage: LibraryStorage) async -> Self {
        do {
            if let document = try storage.loadLyrics(for: track.id) { return .imported(document) }
        } catch {
            return .invalidFile(error.localizedDescription)
        }
        guard !Task.isCancelled, let url = storage.readableAudioURL(for: track) else { return .unavailable }
        do {
            if let document = try await embeddedLyrics(at: url) { return .embedded(document) }
            return .unavailable
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    private static func embeddedLyrics(at url: URL) async throws -> LyricsDocument? {
        let asset = LocalAudioAsset.open(url)
        guard try await !asset.load(.hasProtectedContent) else { return nil }
        try Task.checkCancellation()
        if let text = try? await asset.load(.lyrics), !text.isEmpty, let document = try parseEmbedded(text) {
            return document
        }
        let items = try await asset.load(.metadata)
        for id in [AVMetadataIdentifier.iTunesMetadataLyrics, .id3MetadataUnsynchronizedLyric] {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                try Task.checkCancellation()
                if let text = try? await item.load(.stringValue), !text.isEmpty,
                    let document = try parseEmbedded(text)
                {
                    return document
                }
            }
        }
        return nil
    }

    private static func parseEmbedded(_ text: String) throws -> LyricsDocument? {
        do { return try LyricsDocument(text: text) } catch LyricsError.empty { return nil }
    }

    @concurrent
    static func readSelection(_ source: URL) async throws -> LyricsDocument {
        guard source.isFileURL, source.pathExtension.lowercased() == "lrc" else {
            throw LyricsError.unsupportedFile
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        // A coordinator may resolve a link to its target. Check the original selection
        // while scoped, then validate the coordinated readable URL again before reading.
        let values = try URL(fileURLWithPath: source.path).resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard values.isRegularFile == true, values.isSymbolicLink == false else { throw LyricsError.unsafeFile }
        var coordinatorError: NSError?
        var result: Result<LyricsDocument, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinatorError) { readable in
            result = Result { try LibraryStorage.readLyrics(at: readable) }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw LyricsError.unsafeFile }
        return try result.get()
    }
}
