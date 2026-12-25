// Headless Apple-framework smoke test. The temporary PCM fixture is silent; nothing plays.
import Foundation
import ImageIO
import PlayerCore
import UniformTypeIdentifiers

@main
struct NativeImportCheck {
    enum Failure: Error { case mismatch(String) }

    private static let previewTrackTitle = "A Quiet Orbit"

    private static func require(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure.mismatch(description) }
    }

    private static func silentWAV(frames: Int = 4_410) -> Data {
        var bytes = Data()
        func tag(_ name: String) { bytes.append(contentsOf: name.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) {
            var number = value.littleEndian
            withUnsafeBytes(of: &number) { bytes.append(contentsOf: $0) }
        }
        tag("RIFF")
        little(UInt32(36 + frames * 2))
        tag("WAVE")
        tag("fmt ")
        little(UInt32(16))
        little(UInt16(1))
        little(UInt16(1))
        little(UInt32(44_100))
        little(UInt32(88_200))
        little(UInt16(2))
        little(UInt16(16))
        tag("data")
        little(UInt32(frames * 2))
        bytes.append(Data(repeating: 0, count: frames * 2))
        return bytes
    }

    /// Exercise the same off-main decoder and selection lifecycle used by system Now Playing.
    @MainActor
    private static func checkArtwork(at thumbnail: URL) async throws {
        let loader = NowPlayingArtwork()
        var displayedSizes: [Int?] = []
        let publish: @MainActor (CGImage?) -> Void = { image in
            displayedSizes.append(image.map { max($0.width, $0.height) })
        }
        let first = loader.select(thumbnail, publish: publish)
        try require(first != nil && displayedSizes == [nil], "new selection clears previous cover immediately")
        try require(loader.select(thumbnail, publish: publish) == nil, "in-flight artwork load reused")
        await first?.value
        guard displayedSizes.count == 2, let size = displayedSizes[1] else {
            throw Failure.mismatch("generated local JPEG was not decoded")
        }
        try require((1...AudioImport.thumbnailMaxPixelSize).contains(size), "decoded dimensions are bounded")
        try require(
            loader.select(thumbnail, publish: publish) == nil && displayedSizes.count == 2, "cached cover reused")

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let damaged = temporary.appendingPathComponent("damaged.jpg")
        try Data("not a thumbnail".utf8).write(to: damaged)
        let oversized = temporary.appendingPathComponent("oversized.jpg")
        guard
            let context = CGContext(
                data: nil, width: AudioImport.thumbnailMaxPixelSize + 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let oversizeImage = context.makeImage(),
            let destination = CGImageDestinationCreateWithURL(
                oversized as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.mismatch("oversized thumbnail fixture") }
        CGImageDestinationAddImage(destination, oversizeImage, nil)
        try require(CGImageDestinationFinalize(destination), "oversized JPEG written")
        for unavailable in [damaged, oversized, temporary.appendingPathComponent("missing.jpg")] {
            displayedSizes.removeAll()
            await loader.select(unavailable, publish: publish)?.value
            try require(displayedSizes == [nil], "missing, damaged or oversized artwork omits the cover")
            try require(loader.select(unavailable, publish: publish) == nil, "failed thumbnail is not repeatedly read")
        }

        displayedSizes.removeAll()
        let superseded = loader.select(thumbnail, publish: publish)
        loader.select(nil, publish: publish)
        await superseded?.value
        try require(displayedSizes == [nil, nil], "late result cannot install artwork on a track without a cover")
        print("Passed local artwork loading, cache reuse, missing/corrupt covers and selection invalidation.")
    }

    /// Creates an isolated, synthetic library for a paused simulator UI smoke.
    /// Never loaded by the shipping app except through its normal on-disk catalog reader.
    private static func makePreviewLibrary(at root: URL, thumbnail: URL) throws {
        let manager = FileManager.default
        try require(!manager.fileExists(atPath: root.path), "preview destination already exists")
        let storage = try LibraryStorage(at: root)
        let samples = [
            (previewTrackTitle, "Northern Room", "Quiet Studies"),
            ("Still Water", "Harbor Lines", "Still Water"),
            ("Golden Day", "June Static", "Golden Days"),
            ("Low Tide", "North Window", "Low Tide"),
            ("Soft Edges", "Northern Room", "Quiet Studies"),
            ("Drift", "Milo Vale", "Drift"),
        ]
        var catalog = LibraryCatalog()
        for (index, sample) in samples.enumerated() {
            let id = UUID()
            let frames = (index + 3) * 44_100
            let bytes = silentWAV(frames: frames)
            let track = Track(
                id: id, fileName: "\(id.uuidString).wav", title: sample.0, artist: sample.1,
                album: sample.2, duration: Double(frames) / 44_100, format: "WAV",
                byteCount: Int64(bytes.count), sampleRate: 44_100, codec: "Linear PCM",
                channels: 1, bitDepth: 16, artworkAvailable: index == 0)
            guard let destination = storage.audioURL(for: track) else {
                throw Failure.mismatch("preview audio path")
            }
            try bytes.write(to: destination, options: .withoutOverwriting)
            // Use the project's own icon as an illustrative cover, leaving the other samples without art.
            if track.artworkAvailable == true {
                try manager.copyItem(at: thumbnail, to: storage.artworkURL(for: id))
                try require(LibraryStorage.artworkData(at: storage.artworkURL(for: id)) != nil, "preview thumbnail")
            }
            try catalog.insert(track)
        }
        guard let selected = catalog.tracks.first else { throw Failure.mismatch("preview library is empty") }
        try catalog.toggleFavorite(selected.id)
        try catalog.createPlaylist(named: "Sample playlist")
        if let playlist = catalog.playlists.first {
            try catalog.addTrack(selected.id, to: playlist.id)
        }
        try storage.save(catalog)
        var queue = PlaybackQueue()
        queue.replace(with: catalog.tracks, startingAt: selected.id)
        let checkpoints = PlaybackCheckpointStore(directory: root)
        _ = try checkpoints.saveQueue(queue, position: 1)
        let restored = try checkpoints.restore(using: storage.load().tracks)
        try require(restored?.queue.current?.id == selected.id && restored?.position == 1, "preview checkpoint")
        print("Created a synthetic preview library with a paused queue; no audio played.")
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count == 4, arguments[1] == "--preview-library" {
            try await checkArtwork(at: URL(fileURLWithPath: arguments[3]))
            try makePreviewLibrary(
                at: URL(fileURLWithPath: arguments[2], isDirectory: true),
                thumbnail: URL(fileURLWithPath: arguments[3]))
            return
        }
        try require(arguments.count == 1, "unexpected arguments")
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = try LibraryStorage(at: root.appendingPathComponent("Library", isDirectory: true))
        defer { try? manager.removeItem(at: root) }
        let bytes = silentWAV()
        let source = root.appendingPathComponent("Source.wav")
        try bytes.write(to: source)
        let track = try await AudioImport.prepare(source, storage: storage)
        guard let copy = storage.audioURL(for: track) else { throw Failure.mismatch("copy path") }
        try require(try Data(contentsOf: copy) == bytes, "copy must match original")
        try require(track.format == "WAV" && track.codec == "Linear PCM", "actual container and codec")
        try require(track.sampleRate == 44_100 && track.channels == 1 && track.bitDepth == 16, "PCM format")
        try require(abs(track.duration - 0.1) <= 1 / 44_100.0 && track.byteCount == bytes.count, "source length")
        try require(track.title == "Source" && track.contentHash?.count == 64, "title fallback and fingerprint")

        var catalog = try storage.load()
        try catalog.insert(track)
        try storage.save(catalog)
        let alias = root.appendingPathComponent("A different title.wav")
        try bytes.write(to: alias)
        let duplicate = try await AudioImport.prepare(alias, storage: storage)
        try require(duplicate.contentHash == track.contentHash, "content identity across names")
        do {
            try catalog.insert(duplicate)
            throw Failure.mismatch("duplicate accepted")
        } catch CatalogError.duplicateTrack {}
        try storage.discard(duplicate)

        let broken = root.appendingPathComponent("Broken.mp3")
        try Data("not a media file".utf8).write(to: broken)
        do {
            _ = try await AudioImport.prepare(broken, storage: storage)
            throw Failure.mismatch("unreadable input accepted")
        } catch let error as Failure { throw error } catch {}
        let files = try manager.contentsOfDirectory(at: storage.music, includingPropertiesForKeys: nil)
        try require(files.map(\.lastPathComponent) == [track.fileName], "no leaked failed/duplicate copies")
        try require(try storage.load().tracks == [track], "catalog reload")
        try catalog.remove(track.id)
        try storage.save(catalog)
        try storage.discard(track)
        try require(try Data(contentsOf: source) == bytes, "deletion must not touch source")
        print(
            "Passed native import, source properties, content identity, failure cleanup, persistence and removal. No playback."
        )
    }
}
