// Headless Apple-framework smoke test. The temporary PCM fixture is silent; nothing plays.
import AVFoundation
import Foundation
import ImageIO
import PlayerCore
import SQLite3
import UniformTypeIdentifiers

@main
struct NativeImportCheck {
    enum Failure: Error { case mismatch(String) }

    private static let previewTrackTitle = "A Quiet Orbit"

    private static func configureFixtureDatabase(_ url: URL, sql: String) throws {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE, nil)
        guard let connection else { throw Failure.mismatch("open fixture database") }
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK else { throw Failure.mismatch("open fixture database") }
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else {
            throw Failure.mismatch("configure fixture database")
        }
    }

    private static func require(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure.mismatch(description) }
    }

    /// Inspect only the disposable, silent native fixture and verify no persistent bytes change.
    private static func checkLibraryAudit(
        track: Track, storage: LibraryStorage, catalog: LibraryCatalog, original: URL, bytes: Data
    ) async throws {
        guard let audio = storage.readableAudioURL(for: track) else { throw Failure.mismatch("audit owned file") }
        let before = try Data(contentsOf: storage.index)
        let light = try await storage.audit(tracks: catalog.tracks)
        try require(light.songs.map(\.status) == [.sizeMatched], "lightweight audit")
        let deep = try await storage.audit(
            tracks: catalog.tracks,
            fingerprint: { url, count in
                try AudioImport.fingerprint(url, maximumBytes: count)
            })
        try require(deep.songs.map(\.status) == [.digestVerified], "native digest audit")
        var changed = bytes
        changed[changed.count - 1] ^= 1
        try changed.write(to: audio)
        let mismatch = try await storage.audit(
            tracks: catalog.tracks,
            fingerprint: { url, count in
                try AudioImport.fingerprint(url, maximumBytes: count)
            })
        try require(mismatch.songs.map(\.status) == [.digestMismatch], "same-length altered bytes")
        try bytes.write(to: audio)
        let link = storage.music.appendingPathComponent("\(UUID()).wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        defer { try? FileManager.default.removeItem(at: link) }
        do {
            _ = try AudioImport.fingerprint(link)
            throw Failure.mismatch("fingerprint followed symlink")
        } catch let error as Failure { throw error } catch {}
        let unindexed = try await storage.audit(tracks: catalog.tracks)
        try require(
            unindexed.unindexed.count == 1 && unindexed.unindexed.first?.isRegular == false,
            "unindexed link reported without reading it")
        try require(try Data(contentsOf: storage.index) == before, "audit changed catalog")
        try require(try Data(contentsOf: original) == bytes && Data(contentsOf: audio) == bytes, "audit changed audio")
        print("Passed read-only native size and SHA-256 audit, modified bytes, and symlink rejection.")
    }

    /// Reimport identical silent bytes into a fresh sandbox; nothing is played or copied from a real library.
    private static func checkLibraryBackup(track: Track, original: URL, storage: LibraryStorage, root: URL) async throws
    {
        var source = LibraryCatalog()
        try source.insert(track)
        try source.createPlaylist(named: "Offline")
        try source.addTracks([track.id, track.id], to: source.playlists[0].id, duplicates: .addAnyway)
        try source.toggleFavorite(track.id)
        try source.setPinned(true, target: .song(track.id))
        let exported = try await BackupFiles.export(catalog: source, order: .artist, storage: storage)
        let file = root.appendingPathComponent("Backup.json")
        try exported.write(to: file)
        let replacement = try LibraryStorage(at: root.appendingPathComponent("Reinstall"))
        let newTrack = try await AudioImport.prepare(original, storage: replacement)
        var target = LibraryCatalog()
        try target.insert(newTrack)
        try replacement.save(target)
        let preview = try await BackupFiles.preview(file, catalog: target, storage: replacement)
        try require(preview.missing.isEmpty && newTrack.id != track.id, "verified bytes remap new identity")
        let restored = try preview.restore(replacing: target, in: replacement)
        try require(
            restored.tracks == [newTrack] && restored.playlists[0].trackIDs == [newTrack.id, newTrack.id]
                && restored.playlists[0].entries.map(\.id) == source.playlists[0].entries.map(\.id)
                && restored.favoriteIDs == [newTrack.id] && restored.songOrder == .artist && restored.pins.isEmpty,
            "native backup restores organization only")
        try require(try replacement.load() == restored, "restored organization persisted")
        guard let owned = replacement.readableAudioURL(for: newTrack) else { throw Failure.mismatch("stored song") }
        try require(try Data(contentsOf: original) == Data(contentsOf: owned), "backup restore did not rewrite audio")
        let alias = root.appendingPathComponent("Backup-link.json")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        do {
            _ = try await BackupFiles.preview(alias, catalog: restored, storage: replacement)
            throw Failure.mismatch("backup link was accepted")
        } catch BackupError.invalid {}
        guard var envelope = try JSONSerialization.jsonObject(with: exported) as? [String: Any],
            let encoded = envelope["manifest"] as? String, var payload = Data(base64Encoded: encoded)
        else { throw Failure.mismatch("encoded backup") }
        payload.append(0x20)  // Valid trailing JSON whitespace, but not the originally sealed bytes.
        envelope["manifest"] = payload.base64EncodedString()
        let damaged = root.appendingPathComponent("Damaged-backup.json")
        try JSONSerialization.data(withJSONObject: envelope).write(to: damaged)
        do {
            _ = try await BackupFiles.preview(damaged, catalog: restored, storage: replacement)
            throw Failure.mismatch("changed manifest was accepted")
        } catch BackupError.checksum {}
        // Keep size and name identical; the actual stored bytes rather than the saved digest must be verified.
        var modified = try Data(contentsOf: owned)
        modified[0] ^= 1
        try modified.write(to: owned)
        do {
            _ = try await BackupFiles.preview(file, catalog: restored, storage: replacement)
            throw Failure.mismatch("modified app-owned audio was matched")
        } catch BackupError.conflictingIdentity {}
        try replacement.discard(newTrack)
        let missing = try await BackupFiles.preview(file, catalog: restored, storage: replacement)
        try require(missing.missing.map(\.id) == [track.id], "missing app-owned file prevents restore")
        print("Passed metadata-only native backup, content-verified reinstall restore and missing-file preview.")
    }

    private static func checkPlaylistInterchange(track: Track, original: URL, storage: LibraryStorage, root: URL)
        async throws
    {
        var catalog = LibraryCatalog()
        try catalog.insert(track)
        try catalog.createPlaylist(named: "Road", adding: [track.id, track.id], duplicates: .addAnyway)
        let list = catalog.playlists[0]
        let folder = root.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let external = folder.appendingPathComponent("Renamed.wav")
        let bytes = try Data(contentsOf: original)
        try bytes.write(to: external)
        let exported = try await PlaylistFiles.exportM3U(
            playlist: list, tracks: [track], storage: storage, folder: folder)
        let document = try await PlaylistFiles.read(exported)
        try require(
            document.entries.compactMap(\.relativePath) == ["Renamed.wav", "Renamed.wav"], "portable paths and order")
        let withoutFolder = try await PlaylistFiles.preview(document, tracks: [track], storage: storage)
        try require(withoutFolder.matches == [.missing, .missing], "no path-based guessing or implicit access")
        let withFolder = try await PlaylistFiles.preview(document, tracks: [track], storage: storage, folder: folder)
        try require(
            withFolder.matches == [.matched(track.id), .matched(track.id)], "folder fingerprints match repeated entries"
        )
        let manifest = try await PlaylistFiles.exportManifest(playlist: list, tracks: [track], storage: storage)
        let parsed = try PlaylistInterchange(manifest: manifest)
        let matched = try await PlaylistFiles.preview(parsed, tracks: [track], storage: storage)
        try require(matched.matches == [.matched(track.id), .matched(track.id)], "pathless identity round trip")
        let alias = folder.appendingPathComponent("Alias.wav")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: external)
        let link = try PlaylistInterchange(m3u: Data("Alias.wav".utf8), name: "Link", allowLegacyEncoding: false)
        let rejected = try await PlaylistFiles.preview(link, tracks: [track], storage: storage, folder: folder)
        try require(rejected.matches == [.missing], "a relative symlink is not a trusted file")
        try require(try Data(contentsOf: external) == bytes, "playlist interchange never rewrites audio")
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

    /// Use a non-song fixture in an ID3 USLT frame; the accompanying audio contains only silence.
    private static func checkLocalLyrics(storage: LibraryStorage, root: URL) async throws {
        let sample = "Fixture value 7"
        let body = Data([0, 101, 110, 103, 0]) + Data(sample.utf8)  // Encoding, language, empty descriptor, plain text.
        let tag = Data("USLT".utf8) + Data([0, 0, 0, UInt8(body.count), 0, 0]) + body
        var bytes = Data([73, 68, 51, 3, 0, 0, 0, 0, 0, UInt8(tag.count)]) + tag
        let frame = Data([0xff, 0xfb, 0x90, 0x00]) + Data(repeating: 0, count: 413)
        for _ in 0..<8 { bytes.append(frame) }
        let source = root.appendingPathComponent("LocalLyrics.mp3")
        try bytes.write(to: source)
        let track = try await AudioImport.prepare(source, storage: storage)
        guard case .embedded(let embedded) = await LocalLyrics.load(for: track, from: storage) else {
            throw Failure.mismatch("ID3 embedded lyric metadata unavailable")
        }
        try require(embedded.untimedLines == [sample], "embedded metadata remains plain text")

        let selection = root.appendingPathComponent("Selected.lrc")
        let fileBytes = Data("[00:00.10]Fixture value 9".utf8)
        try fileBytes.write(to: selection)
        let link = root.appendingPathComponent("Linked.lrc")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: selection)
        do {
            _ = try await LocalLyrics.readSelection(link)
            throw Failure.mismatch("a selected lyric link was accepted")
        } catch LyricsError.unsafeFile {}
        let imported = try await LocalLyrics.readSelection(selection)
        try storage.saveLyrics(imported, for: track.id)
        guard case .imported(let restored) = await LocalLyrics.load(for: track, from: storage) else {
            throw Failure.mismatch("selected local lyric file did not take precedence")
        }
        try require(restored.activeRange(at: 0.1) == 0..<1, "selected timestamp")
        try require(
            restored.timedLines.first?.seekPosition(in: track.duration) == min(0.1, track.duration),
            "selected seek target")
        try storage.removeLyrics(for: track.id)
        guard case .embedded(let fallback) = await LocalLyrics.load(for: track, from: storage) else {
            throw Failure.mismatch("removing sidecar must restore the embedded fallback")
        }
        try require(fallback == embedded, "embedded metadata after removing sidecar")
        guard let copy = storage.readableAudioURL(for: track) else { throw Failure.mismatch("owned lyric audio path") }
        try require(try Data(contentsOf: copy) == bytes, "lyrics must not rewrite audio")
        try require(try Data(contentsOf: selection) == fileBytes, "selected LRC bytes untouched")
        try storage.discard(track)
        print("Passed embedded lyric extraction, coordinated local association and removal; no playback.")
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
            try catalog.setPinned(true, target: .playlist(playlist.id))
        }
        try catalog.setPinned(true, target: .album(selected.id))
        catalog.movePins(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        try storage.save(catalog)
        try require(try storage.load().pins == catalog.pins, "preview pin order persisted")
        var queue = PlaybackQueue()
        queue.replace(with: catalog.tracks, startingAt: selected.id)
        let checkpoints = PlaybackCheckpointStore(directory: root)
        _ = try checkpoints.saveQueue(queue, position: 1)
        let restored = try checkpoints.restore(using: storage.load().tracks)
        try require(restored?.queue.current?.id == selected.id && restored?.position == 1, "preview checkpoint")
        print("Created a synthetic preview library with a paused queue; no audio played.")
    }

    /// Exercise the actual Apple SQLite VFS with its no-follow flag before the larger importer fixture.
    /// Report only numeric result codes, not database paths or diagnostics containing local data.
    private static func checkNativeSQLitePath(_ root: URL) throws {
        let probe = root.appendingPathComponent("PathProbe.sqlite3")
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
        let status = probe.withUnsafeFileSystemRepresentation { path in
            guard let path else { return SQLITE_CANTOPEN }
            return sqlite3_open_v2(path, &connection, flags, nil)
        }
        let extended = connection.map { sqlite3_extended_errcode($0) } ?? status
        if let connection { sqlite3_close(connection) }
        try require(status == SQLITE_OK, "native no-follow SQLite create failed: \(status)/\(extended)")
        try FileManager.default.removeItem(at: probe)
        FileHandle.standardError.write(Data("Native smoke: canonical SQLite path passed\n".utf8))
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count == 4, arguments[1] == "--preview-library" {
            try await checkArtwork(at: URL(fileURLWithPath: arguments[3]))
            // The CI-owned temporary parent may use Darwin's /var alias.
            let requested = URL(fileURLWithPath: arguments[2], isDirectory: true)
            let parent = try LibraryStorage.canonicalSystemDirectory(requested.deletingLastPathComponent())
            try makePreviewLibrary(
                at: parent.appendingPathComponent(requested.lastPathComponent, isDirectory: true),
                thumbnail: URL(fileURLWithPath: arguments[3]))
            return
        }
        try require(arguments.count == 1, "unexpected arguments")
        let manager = FileManager.default
        let root = try LibraryStorage.canonicalSystemDirectory(manager.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        try checkNativeSQLitePath(root)
        FileHandle.standardError.write(Data("Native smoke: initialize owned catalog\n".utf8))
        let storage = try LibraryStorage(at: root.appendingPathComponent("Library", isDirectory: true))
        FileHandle.standardError.write(Data("Native smoke: batch import\n".utf8))
        try await checkBulkImport(root: root)
        FileHandle.standardError.write(Data("Native smoke: local lyrics and tags\n".utf8))
        try await checkLocalLyrics(storage: storage, root: root)
        try await checkTaggedImport(storage: storage, root: root)
        let bytes = silentWAV()
        let source = root.appendingPathComponent("Source.wav")
        try bytes.write(to: source)
        try await checkM4AImport(from: source, storage: storage, root: root)
        let track = try await AudioImport.prepare(source, storage: storage)
        guard let copy = storage.audioURL(for: track) else { throw Failure.mismatch("copy path") }
        try require(try Data(contentsOf: copy) == bytes, "copy must match original")
        try require(track.format == "WAV" && track.codec == "Linear PCM", "actual container and codec")
        try require(track.sampleRate == 44_100 && track.channels == 1 && track.bitDepth == 16, "PCM format")
        try require(track.sourceEncoding == .lossless, "classify the observed PCM stream")
        guard let audioStream = try await LocalAudioAsset.open(source).loadTracks(withMediaType: .audio).first else {
            throw Failure.mismatch("missing silent PCM stream")
        }
        let reportedBitrate = try? await audioStream.load(.estimatedDataRate)
        let expectedBitrate = reportedBitrate.flatMap { $0.isFinite && $0 > 0 ? Double($0) : nil }
        try require(track.estimatedBitrate == expectedBitrate, "persist only a reported audio stream bitrate")
        try require(abs(track.duration - 0.1) <= 1 / 44_100.0 && track.byteCount == bytes.count, "source length")
        try require(track.albumTags == AlbumTags(), "untagged local file was inspected")
        try require(track.replayGain == ReplayGainTags(), "untagged ReplayGain header was inspected")
        try require(track.title == "Source" && track.contentHash?.count == 64, "title fallback and fingerprint")

        var catalog = try storage.load()
        try catalog.insert(track)
        try storage.save(catalog)
        try await checkLibraryAudit(track: track, storage: storage, catalog: catalog, original: source, bytes: bytes)
        try await checkLibraryBackup(track: track, original: source, storage: storage, root: root)
        try await checkPlaylistInterchange(track: track, original: source, storage: storage, root: root)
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

        var queue = PlaybackQueue()
        queue.startCollection([track, track], shuffled: true)
        queue.selectEntry(queue.entries[1].id)
        let expected = queue
        let position = track.duration / 2
        guard let bookmark = PlaybackBookmark(beforeEditing: queue, position: position),
            queue.clearKeepingCurrent(ifMatching: expected)
        else { throw Failure.mismatch("queue edit snapshot") }
        let recovered = try await bookmark.recoverQueue(using: catalog.tracks, in: storage, excluding: [])
        try require(
            recovered.queue.entries == expected.entries && recovered.queue.currentEntryID == expected.currentEntryID
                && recovered.queue.isShuffled && recovered.position == position && recovered.missingOccurrences == 0,
            "queue recovery of both occurrences of an imported silent file")
        try require(try Data(contentsOf: source) == bytes, "queue recovery did not rewrite the original")
        try catalog.remove(track.id)
        try storage.save(catalog)
        try storage.discard(track)
        try require(try Data(contentsOf: source) == bytes, "deletion must not touch source")
        print(
            "Passed native import, source properties, content identity, failure cleanup, persistence and removal. No playback."
        )
    }

    @MainActor
    private static func checkBulkImport(root: URL) async throws {
        let manager = FileManager.default
        let folder = root.appendingPathComponent("Selected folder", isDirectory: true)
        let album = folder.appendingPathComponent("Album", isDirectory: true)
        try manager.createDirectory(at: album, withIntermediateDirectories: true)
        let first = folder.appendingPathComponent("First.wav")
        let nested = album.appendingPathComponent("Second.wav")
        let alias = album.appendingPathComponent("Renamed duplicate.wav")
        let firstBytes = silentWAV(frames: 1_000)
        let nestedBytes = silentWAV(frames: 2_000)
        try firstBytes.write(to: first)
        try firstBytes.write(to: alias)
        try nestedBytes.write(to: nested)
        try Data("not audio".utf8).write(to: folder.appendingPathComponent("Notes.txt"))
        try Data("not a media file".utf8).write(to: folder.appendingPathComponent("Invalid.mp3"))
        let link = album.appendingPathComponent("Linked.wav")
        try manager.createSymbolicLink(at: link, withDestinationURL: first)
        try silentWAV(frames: 500).write(to: folder.appendingPathComponent(".Hidden.wav"))
        let package = folder.appendingPathComponent("Fixture.app", isDirectory: true)
        let contents = package.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try manager.createDirectory(at: resources, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "local.fixture.package", "CFBundlePackageType": "APPL", "CFBundleName": "Fixture",
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try require(try package.resourceValues(forKeys: [.isPackageKey]).isPackage == true, "package fixture")
        try silentWAV(frames: 600).write(to: resources.appendingPathComponent("Inside.wav"))

        let expectedNames = ["First.wav", "Invalid.mp3", "Renamed duplicate.wav", "Second.wav"]
        func discoveryMismatch(_ selection: ImportSelection) -> String? {
            let names = selection.files.map(\.url.lastPathComponent).sorted()
            if selection.total == 6 && names == expectedNames && selection.unsupported == 1
                && selection.failed == 1 && !selection.limitReached
            {
                return nil
            }
            return
                "total=\(selection.total) candidates=\(names) unsupported=\(selection.unsupported) failed=\(selection.failed) limited=\(selection.limitReached)"
        }
        var direct = ImportSelection()
        direct.scan(folder)
        if let mismatch = discoveryMismatch(direct) {
            throw Failure.mismatch("direct folder discovery: \(mismatch)")
        }
        let coordinated = await AudioImport.discover([folder])
        if let mismatch = discoveryMismatch(coordinated) {
            throw Failure.mismatch(
                "coordinated folder discovery: \(mismatch); \(coordinatorProbe(folder, metadataOnly: true))"
            )
        }
        for source in coordinated.files {
            do { try source.validateFile(at: source.url) } catch {
                throw Failure.mismatch(
                    "discovered fixture validation \(source.url.lastPathComponent): \(errorType(error)); \(validationProbe(source))"
                )
            }
        }

        // Darwin's /var and /private/var names describe the same temporary folder. Validate both
        // representations explicitly without relaxing containment or permitting symbolic-link descendants.
        let alternatePath: String?
        if folder.path.hasPrefix("/private/var/") {
            alternatePath = String(folder.path.dropFirst("/private".count))
        } else if folder.path.hasPrefix("/var/") {
            alternatePath = "/private" + folder.path
        } else {
            alternatePath = nil
        }
        if let alternatePath {
            let alternate = URL(fileURLWithPath: alternatePath, isDirectory: true)
            let alternateFile = alternate.appendingPathComponent("First.wav")
            for source in [ImportSource(alternateFile, folder: folder), ImportSource(first, folder: alternate)] {
                do { try source.validateFile(at: source.url) } catch {
                    throw Failure.mismatch(
                        "equivalent temporary-folder path: \(errorType(error)); \(validationProbe(source))")
                }
            }
        }

        let storage = try LibraryStorage(at: root.appendingPathComponent("Batch Library", isDirectory: true))
        var catalog = LibraryCatalog()
        func accept(_ track: Track) throws {
            var updated = catalog
            try updated.insert(track)
            try storage.save(updated)
            catalog = updated
        }
        var progress = ImportReport()
        await AudioImport.runBatch(
            [folder], storage: storage,
            accept: { try accept($0) }, update: { progress = $0 })
        if progress.total != 6 || progress.imported != 2 || progress.duplicates != 1
            || progress.unsupported != 2 || progress.failed != 1 || progress.cancelled != 0
        {
            let outcomes = try await probeBatchSources(coordinated.files, root: root)
            throw Failure.mismatch(
                "mixed folder and nested duplicate counts: total=\(progress.total ?? -1) imported=\(progress.imported) duplicates=\(progress.duplicates) unsupported=\(progress.unsupported) failed=\(progress.failed) cancelled=\(progress.cancelled); fixtures: \(outcomes)"
            )
        }
        try require(try storage.load() == catalog && catalog.tracks.count == 2, "batch index persisted")
        try require(try manager.contentsOfDirectory(atPath: storage.music.path).count == 2, "batch copy cleanup")
        for track in catalog.tracks {
            guard let file = storage.readableAudioURL(for: track) else { throw Failure.mismatch("batch copy missing") }
            let expected = track.byteCount == firstBytes.count ? firstBytes : nestedBytes
            try require(try Data(contentsOf: file) == expected, "batch audio bytes preserved")
        }

        // Stop after a new copy is staged but before its acceptance. The actual batch must discard
        // that candidate, count it and the remaining item as cancelled, and retain both old tracks.
        let third = root.appendingPathComponent("Third.wav")
        let fourth = root.appendingPathComponent("Fourth.wav")
        try silentWAV(frames: 3_000).write(to: third)
        try silentWAV(frames: 4_000).write(to: fourth)
        let cancelled = await Task { @MainActor in
            var report = ImportReport()
            await AudioImport.runBatch(
                [third, fourth], storage: storage,
                accept: { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    try Task.checkCancellation()
                }, update: { report = $0 })
            return report
        }.value
        try require(
            cancelled.total == 2 && cancelled.cancelled == 2 && cancelled.imported == 0,
            "cancelled batch counts")
        try require(try storage.load() == catalog, "cancellation keeps committed library")
        try require(try manager.contentsOfDirectory(atPath: storage.music.path).count == 2, "cancelled copy cleaned up")

        // Cancel after a successful transaction in this batch, not only before its first commit.
        let stopped = await Task { @MainActor in
            var report = ImportReport()
            await AudioImport.runBatch(
                [third, fourth], storage: storage,
                accept: { try accept($0) },
                update: {
                    report = $0
                    if report.imported == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                })
            return report
        }.value
        try require(stopped.imported == 1 && stopped.cancelled == 1, "partial batch counts")
        try require(try storage.load() == catalog && catalog.tracks.count == 3, "partial batch commit retained")

        // Fail after earlier catalog row writes and before the final settings update, exercising actual rollback.
        // The newly copied audio must still be cleaned up by the existing import acceptance boundary.
        let committedBeforeFailure = try storage.load()
        try configureFixtureDatabase(
            storage.index,
            sql: """
                CREATE TRIGGER fixture_failure BEFORE UPDATE ON settings
                BEGIN SELECT RAISE(ABORT, 'fixture failure'); END
                """)
        await AudioImport.runBatch(
            [fourth], storage: storage,
            accept: { try accept($0) }, update: { progress = $0 })
        try require(progress.failed == 1 && progress.imported == 0, "failed transaction counts")
        try configureFixtureDatabase(storage.index, sql: "DROP TRIGGER fixture_failure")
        let reopened = try LibraryStorage(at: storage.root)
        try require(try reopened.load() == committedBeforeFailure, "committed catalog rows preserved")
        try require(try manager.contentsOfDirectory(atPath: storage.music.path).count == 3, "failed copy cleaned up")

        // Inject a low-storage error at the same real acceptance boundary: the candidate's
        // newly owned files must still be rolled back, and the report must not claim import.
        await AudioImport.runBatch(
            [fourth], storage: storage,
            accept: { _ in throw CocoaError(.fileWriteOutOfSpace) }, update: { progress = $0 })
        try require(progress.failed == 1 && progress.imported == 0, "out-of-space failure counts")
        try require(try manager.contentsOfDirectory(atPath: storage.music.path).count == 3, "out-of-space cleanup")
        try require(try storage.load() == catalog, "out-of-space keeps committed tracks")

        // Missing selections and originals remain untouched, including links and unsupported items.
        await AudioImport.runBatch(
            [root.appendingPathComponent("Missing.wav")], storage: storage,
            accept: { try accept($0) }, update: { progress = $0 })
        try require(progress.failed == 1 && progress.total == 1, "unavailable source counted")
        try require(try Data(contentsOf: first) == firstBytes, "folder source unchanged")
        try require(try Data(contentsOf: nested) == nestedBytes, "nested source unchanged")
        try require(try Data(contentsOf: alias) == firstBytes, "duplicate source unchanged")
        print("Passed nested batch counts, cancellation before commit, failed catalog write and source preservation.")
    }

    // Failure-only diagnostics for the disposable native fixture. Keep paths, tag values and
    // localized provider error messages out of logs; the enum/domain/code and URL equality are sufficient.
    private static func errorType(_ error: any Error) -> String {
        if let failure = error as? AudioImport.Failure { return "AudioImport.\(failure)" }
        if let catalog = error as? CatalogError { return "Catalog.\(catalog)" }
        let failure = error as NSError
        return "\(failure.domain):\(failure.code)"
    }

    private static func pathAgreement(_ lhs: URL, _ rhs: URL) -> String {
        [
            "samePath=\(lhs.path == rhs.path)",
            "sameStandardizedPath=\(lhs.standardizedFileURL.path == rhs.standardizedFileURL.path)",
            "sameResolvedPath=\(lhs.resolvingSymlinksInPath().path == rhs.resolvingSymlinksInPath().path)",
        ].joined(separator: ",")
    }

    private static func validationProbe(_ source: ImportSource) -> String {
        guard let folder = source.folder else { return "folder absent" }
        let path = source.url.pathComponents
        let prefix = folder.pathComponents
        let normalized = source.url.standardizedFileURL.path.split(separator: "/")
        let normalizedRoot = folder.standardizedFileURL.path.split(separator: "/")
        let common = zip(path, prefix).prefix { $0.0 == $0.1 }.count
        func flags(_ url: URL) -> String {
            var fresh = url
            fresh.removeAllCachedResourceValues()
            do {
                let values = try fresh.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                return
                    "dir=\(String(describing: values.isDirectory)),regular=\(String(describing: values.isRegularFile)),link=\(String(describing: values.isSymbolicLink))"
            } catch { return errorType(error) }
        }
        let relativeCount = max(1, normalized.count - normalizedRoot.count)
        var rawAncestor = source.url.absoluteURL
        for _ in 0..<relativeCount { rawAncestor.deleteLastPathComponent() }
        return [
            "rawDepth=\(path.count)/\(prefix.count),common=\(common)",
            "normalizedDepth=\(normalized.count)/\(normalizedRoot.count),normalizedPrefix=\(normalized.starts(with: normalizedRoot))",
            "ancestorAgreement[\(pathAgreement(rawAncestor, folder))]",
            "safe=\(ImportSource.hasSafePath(source.url))/\(ImportSource.hasSafePath(folder))",
            "file[\(flags(source.url))],folder[\(flags(folder))],ancestor[\(flags(rawAncestor))]",
        ].joined(separator: ",")
    }

    private static func coordinatorProbe(_ url: URL, metadataOnly: Bool, source: ImportSource? = nil) -> String {
        var coordinatorError: NSError?
        var outcome = "callback absent"
        NSFileCoordinator().coordinate(
            readingItemAt: url, options: metadataOnly ? .immediatelyAvailableMetadataOnly : [], error: &coordinatorError
        ) { readable in
            outcome = "callback \(pathAgreement(readable, url))"
            if let source {
                do {
                    try source.validateFile(at: readable)
                    outcome += " containment=valid"
                } catch {
                    outcome += " containment=\(errorType(error))"
                }
            }
        }
        if let coordinatorError { outcome += " coordinatorError=\(errorType(coordinatorError))" }
        return outcome
    }

    @MainActor
    private static func probeBatchSources(_ sources: [ImportSource], root: URL) async throws -> String {
        let storage = try LibraryStorage(at: root.appendingPathComponent("Import Diagnostics", isDirectory: true))
        var catalog = LibraryCatalog()
        var outcomes: [String] = []
        for source in sources {
            let name = source.url.lastPathComponent
            do {
                let track = try await AudioImport.prepare(source, storage: storage)
                do {
                    try catalog.insert(track)
                    outcomes.append("\(name)=prepared")
                } catch {
                    outcomes.append("\(name)=\(errorType(error))")
                }
                try storage.discard(track)
            } catch {
                outcomes.append(
                    "\(name)=\(errorType(error)) [\(coordinatorProbe(source.url, metadataOnly: false, source: source))]"
                )
            }
        }
        return outcomes.joined(separator: "; ")
    }

    /// ID3v2.3 tags followed by eight MPEG-1 Layer III frames with no coded audio samples.
    private static func checkTaggedImport(storage: LibraryStorage, root: URL) async throws {
        var tags = Data()
        for (frame, text) in [
            ("TALB", "Two Discs"), ("TPE1", "Guest"), ("TPE2", "Collection"),
            ("TCON", "Jazz"), ("TRCK", "03/12"), ("TPOS", "2/2"),
            ("TCOM", "Fixture composer"), ("TEXT", "Fixture lyricist"), ("TBPM", "123"), ("TKEY", "Am"),
            ("TXXX", "REPLAYGAIN_TRACK_GAIN\0-6.0 dB"),
            ("TXXX", "REPLAYGAIN_TRACK_PEAK\u{0}1.05"),
        ] {
            let value = [UInt8(0)] + Array(text.utf8)  // Latin-1 text frame
            tags.append(contentsOf: frame.utf8)
            tags.append(contentsOf: [0, 0, 0, UInt8(value.count), 0, 0])
            tags.append(contentsOf: value)
        }
        // The complete tag fits in two synchsafe bytes.
        try require(tags.count < 16_384, "fixture tag too large")
        var bytes = Data([73, 68, 51, 3, 0, 0, 0, 0, UInt8(tags.count >> 7), UInt8(tags.count & 127)])
        bytes.append(tags)
        let silentFrame = Data([0xff, 0xfb, 0x90, 0x00]) + Data(repeating: 0, count: 413)
        for _ in 0..<8 { bytes.append(silentFrame) }
        let source = root.appendingPathComponent("Tagged.mp3")
        try bytes.write(to: source)
        let imported = try await AudioImport.prepare(source, storage: storage)
        let expected = AlbumTags(artist: "Collection", disc: 2, track: 3)
        try require(imported.artist == "Guest" && imported.album == "Two Discs", "performer and album")
        try require(imported.albumTags == expected, "ID3 album artist, disc and track")
        try require(
            imported.genre == "Jazz" && imported.releaseYear == nil && imported.addedAt != nil, "local search metadata")
        try require(
            imported.credits?[.composer] == "Fixture composer"
                && imported.credits?[.songwriter] == "Fixture lyricist"
                && imported.credits?[.bpm] == "123" && imported.credits?[.musicalKey] == "Am",
            "explicit embedded ID3 credits and tempo")
        let expectedGain = ReplayGainTags(trackGain: -6, trackPeak: 1.05)
        try require(imported.replayGain == expectedGain, "ID3 ReplayGain metadata")
        try FileManager.default.removeItem(at: source)  // Refresh must need only the app-owned copy.
        let refreshed = try await AudioImport.refreshLibraryTags(for: [imported], storage: storage)
        try require(
            refreshed[imported.id]?.album == expected && refreshed[imported.id]?.descriptive.genre == "Jazz",
            "album refresh from owned copy")
        let refreshedGain = try await AudioImport.refreshReplayGainTags(for: [imported], storage: storage)
        try require(refreshedGain[imported.id] == expectedGain, "ReplayGain refresh from owned copy")
        guard let copy = storage.readableAudioURL(for: imported) else { throw Failure.mismatch("tagged copy") }
        try require(try Data(contentsOf: copy) == bytes, "metadata scan must not rewrite audio")
        var altered = bytes
        altered.append(0)
        try altered.write(to: copy)
        let rejectedRefresh = try await AudioImport.refreshLibraryTags(for: [imported], storage: storage)
        try require(rejectedRefresh.isEmpty, "changed-size file must not supply refreshed tags")
        try bytes.write(to: copy)
        try storage.discard(imported)
    }

    /// Generate an actual tagged MPEG-4 container from the private silent WAV fixture.
    private static func checkM4AImport(from silence: URL, storage: LibraryStorage, root: URL) async throws {
        let file = root.appendingPathComponent("Tagged.m4a")
        guard
            let session = AVAssetExportSession(
                asset: LocalAudioAsset.open(silence), presetName: AVAssetExportPresetAppleM4A)
        else { throw Failure.mismatch("cannot export silent M4A fixture") }
        let artist = AVMutableMetadataItem()
        artist.identifier = .iTunesMetadataAlbumArtist
        artist.dataType = kCMMetadataBaseDataType_UTF8 as String
        artist.value = "Collection" as NSString

        let oversizedArtist = AVMutableMetadataItem()
        oversizedArtist.identifier = .iTunesMetadataAlbumArtist
        oversizedArtist.dataType = kCMMetadataBaseDataType_UTF8 as String
        oversizedArtist.value = String(repeating: "a", count: 1025) as NSString
        let invalid = await AudioImport.albumTags(in: [oversizedArtist])
        try require(invalid.artist == nil, "oversized album artist must not be truncated into a release identity")

        func number(_ id: AVMetadataIdentifier, _ bytes: [UInt8]) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = id
            item.dataType = kCMMetadataBaseDataType_RawData as String
            item.value = Data(bytes) as NSData
            return item
        }
        let released = AVMutableMetadataItem()
        released.identifier = .iTunesMetadataReleaseDate
        released.dataType = kCMMetadataBaseDataType_UTF8 as String
        released.value = "2020-05-12" as NSString
        let composer = AVMutableMetadataItem()
        composer.identifier = .iTunesMetadataComposer
        composer.dataType = kCMMetadataBaseDataType_UTF8 as String
        composer.value = "M4A composer" as NSString
        session.metadata = [
            released, artist, composer, number(.iTunesMetadataTrackNumber, [0, 0, 0, 3, 0, 12, 0, 0]),
            number(.iTunesMetadataDiscNumber, [0, 0, 0, 2, 0, 2]),
        ]
        try await session.export(to: file, as: .m4a)
        let imported = try await AudioImport.prepare(file, storage: storage)
        try require(imported.albumTags == AlbumTags(artist: "Collection", disc: 2, track: 3), "M4A album tags")
        try require(
            imported.releaseYear == 2020 && imported.genre == nil, "actual iTunes release tag and missing genre")
        try require(imported.credits?[.composer] == "M4A composer", "actual iTunes composer tag")
        guard let copy = storage.readableAudioURL(for: imported) else { throw Failure.mismatch("M4A copy") }
        try require(try Data(contentsOf: copy) == Data(contentsOf: file), "import must not re-encode M4A")
        try storage.discard(imported)
    }
}
