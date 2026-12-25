import Foundation
import ImageIO
import PlayerCore
import UniformTypeIdentifiers

/// A generated thumbnail's URL identifies the track. Even a failed load is not retried on transport updates.
@MainActor
final class NowPlayingArtwork {
    private var selectedURL: URL?
    private var pending: Task<Void, Never>?

    /// Clear the previous cover synchronously. Only the current selection may publish a decoded cover later.
    @discardableResult
    func select(_ url: URL?, publish: @escaping @MainActor (CGImage?) -> Void) -> Task<Void, Never>? {
        guard url != selectedURL else { return nil }
        selectedURL = url
        pending?.cancel()
        pending = nil
        publish(nil)
        guard let url else { return nil }
        let task = Task { [weak self] in
            let image = await Self.decode(url)
            guard !Task.isCancelled, let self, selectedURL == url else { return }
            pending = nil
            if let image { publish(image) }
        }
        pending = task
        return task
    }

    @concurrent
    private static func decode(_ url: URL) async -> CGImage? {
        guard !Task.isCancelled, url.isFileURL,
            let data = LibraryStorage.artworkData(at: url),
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
            CGImageSourceGetStatus(source) == .statusComplete,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            (1...AudioImport.thumbnailMaxPixelSize).contains(width),
            (1...AudioImport.thumbnailMaxPixelSize).contains(height), !Task.isCancelled
        else { return nil }
        // Reject unexpected source dimensions before decoding, not just when handing the image to MediaPlayer.
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
