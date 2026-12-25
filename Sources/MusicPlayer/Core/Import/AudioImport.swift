import AVFoundation
import AudioToolbox
import CryptoKit
import Darwin
import Foundation
import ImageIO
import PlayerCore
import UniformTypeIdentifiers

enum LocalAudioAsset {
    static func open(_ url: URL) -> AVURLAsset {
        AVURLAsset(
            url: url,
            options: [
                AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
            ])
    }
}

enum AudioImport {
    static let thumbnailMaxPixelSize = 480

    enum Failure: LocalizedError {
        case unsupported, unreadable, protected, providerUnavailable

        var errorDescription: String? {
            switch self {
            case .unsupported: "Choose an MP3, FLAC, WAV, AAC, M4A, ALAC, AIFF or CAF audio file."
            case .unreadable: "This file does not contain a supported local audio stream."
            case .protected: "Protected files cannot be imported."
            case .providerUnavailable: "Files could not provide a readable local copy."
            }
        }
    }

    /// Inspect only metadata while discovering selected directories; the Files provider may
    /// materialize an authorized audio file later, during its individual coordinated copy.
    @concurrent
    static func discover(_ selections: [URL]) async -> ImportSelection {
        var result = ImportSelection()
        for selection in selections {
            guard !Task.isCancelled, !result.limitReached else { break }
            let scoped = selection.startAccessingSecurityScopedResource()
            defer { if scoped { selection.stopAccessingSecurityScopedResource() } }
            // Do not let coordination resolve a symbolic-link root.
            var fresh = selection
            fresh.removeAllCachedResourceValues()
            guard ImportSource.hasSafePath(selection),
                let kind = try? fresh.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
                kind.isSymbolicLink == false
            else {
                result.recordUnreadableSelection()
                continue
            }
            if kind.isDirectory == true {
                var error: NSError?
                var coordinated = false
                let before = result
                NSFileCoordinator().coordinate(
                    readingItemAt: selection, options: .immediatelyAvailableMetadataOnly, error: &error
                ) { directory in
                    // The provider may relocate a coordinated item. Require the original selected
                    // path so descendants retain the exact folder scope we can reopen later.
                    guard directory.standardizedFileURL.path == selection.standardizedFileURL.path else { return }
                    coordinated = true
                    result.scan(selection)
                }
                if !coordinated || error != nil {
                    result = before
                    result.recordUnreadableSelection()
                }
            } else {
                result.scan(selection)
            }
        }
        return result
    }

    /// Commit each file independently. The catalog owner accepts a fully staged track or
    /// throws without publishing it; a failed acceptance discards only that staged copy.
    @MainActor
    static func runBatch(
        _ urls: [URL], storage: LibraryStorage, accept: @MainActor (Track) async throws -> Void,
        update: @MainActor (ImportReport) -> Void
    ) async {
        let selection = await discover(urls)
        var report = ImportReport(
            total: selection.total, unsupported: selection.unsupported, failed: selection.failed,
            incompleteScan: Task.isCancelled, limitReached: selection.limitReached)
        update(report)
        for (index, source) in selection.files.enumerated() {
            if Task.isCancelled {
                report.cancelled = selection.files.count - index
                break
            }
            do {
                let candidate = try await prepare(source, storage: storage)
                do {
                    try Task.checkCancellation()
                    try await accept(candidate)
                } catch {
                    try? storage.discard(candidate)
                    throw error
                }
                report.imported += 1
            } catch CatalogError.duplicateTrack {
                report.duplicates += 1
            } catch Failure.unsupported, Failure.protected, Failure.unreadable {
                report.unsupported += 1
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report.cancelled = selection.files.count - index
                    break
                }
                report.failed += 1
                if report.firstFailure == nil {
                    report.firstFailure = String(error.localizedDescription.prefix(512))
                }
            }
            update(report)
        }
        update(report)
    }

    static func prepare(_ url: URL, storage: LibraryStorage) async throws -> Track {
        try await prepare(ImportSource(url), storage: storage)
    }

    static func prepare(_ source: ImportSource, storage: LibraryStorage) async throws -> Track {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let ext = source.url.pathExtension.lowercased()
            guard source.hasSupportedExtension else { throw Failure.unsupported }
            let id = UUID()
            let url = try copyFromProvider(source, id: id, ext: ext, storage: storage)
            let artworkURL = storage.artworkURL(for: id)
            do {
                try Task.checkCancellation()
                #if os(iOS)
                    // A provider's stronger protection class must not break next-track playback on lock.
                    try FileManager.default.setAttributes(
                        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                        ofItemAtPath: url.path)
                #endif
                let container = try containerName(at: url)
                let asset = LocalAudioAsset.open(url)
                guard try await !asset.load(.hasProtectedContent) else { throw Failure.protected }
                guard try await asset.load(.isPlayable),
                    let stream = try await asset.loadTracks(withMediaType: .audio).first
                else { throw Failure.unreadable }
                let duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0 else { throw Failure.unreadable }

                let metadata = (try? await asset.load(.commonMetadata)) ?? []
                let title = await text(.commonIdentifierTitle, in: metadata)
                let artist = await text(.commonIdentifierArtist, in: metadata)
                let album = await text(.commonIdentifierAlbumName, in: metadata)
                let tags = try? await readLibraryTags(in: asset)
                let descs = (try? await stream.load(.formatDescriptions)) ?? []
                let asbd = descs.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
                let estimatedBitrate = try? await stream.load(.estimatedDataRate)
                let rate = asbd?.mSampleRate
                let channelCount = Int(asbd?.mChannelsPerFrame ?? 0)
                let bits = Int(asbd?.mBitsPerChannel ?? 0)
                let (digest, size) = try fingerprint(url)
                let artwork = await saveThumbnail(metadata, to: artworkURL)
                let replayGain = try? ReplayGainTags.read(from: url)
                try Task.checkCancellation()
                return Track(
                    id: id, fileName: url.lastPathComponent,
                    title: title ?? source.url.deletingPathExtension().lastPathComponent,
                    artist: artist ?? "Unknown artist", album: album ?? "Unknown album",
                    duration: duration, format: container, byteCount: size,
                    sampleRate: rate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                    codec: asbd.map { codecName($0.mFormatID) },
                    channels: channelCount > 0 ? channelCount : nil, bitDepth: bits > 0 ? bits : nil,
                    estimatedBitrate: estimatedBitrate.map { Double($0) },
                    contentHash: digest, artworkAvailable: artwork, albumTags: tags?.album, replayGain: replayGain,
                    descriptiveTags: tags?.descriptive, addedAt: Date(), credits: tags?.credits)
            } catch {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: artworkURL)
                throw error
            }
        }
        return try await withTaskCancellationHandler(
            operation: { try await worker.value },
            onCancel: { worker.cancel() })
    }

    /// Keep Files provider scope and coordination around the byte copy only, never around playback.
    private static func copyFromProvider(_ source: ImportSource, id: UUID, ext: String, storage: LibraryStorage) throws
        -> URL
    {
        let folderScoped = source.folder?.startAccessingSecurityScopedResource() == true
        defer { if folderScoped { source.folder?.stopAccessingSecurityScopedResource() } }
        let scoped = source.url.startAccessingSecurityScopedResource()
        defer { if scoped { source.url.stopAccessingSecurityScopedResource() } }
        try source.validateFile(at: source.url)
        try Task.checkCancellation()
        var coordinatorError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source.url, options: [], error: &coordinatorError) { readable in
            result = Result {
                try Task.checkCancellation()
                try source.validateFile(at: readable)
                return try storage.copyOriginal(at: readable, to: id, fileExtension: ext)
            }
        }
        if let coordinatorError {
            if case .success(let ownedCopy) = result { try? FileManager.default.removeItem(at: ownedCopy) }
            throw coordinatorError
        }
        guard let result else { throw Failure.providerUnavailable }
        return try result.get()
    }

    /// Audio Toolbox identifies the local container itself; a file extension is not a codec or a format probe.
    private static func containerName(at url: URL) throws -> String {
        var handle: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &handle) == noErr, let handle else {
            throw Failure.unreadable
        }
        defer { AudioFileClose(handle) }
        var code: AudioFileTypeID = 0
        var size = UInt32(MemoryLayout.size(ofValue: code))
        guard AudioFileGetProperty(handle, kAudioFilePropertyFileFormat, &size, &code) == noErr else {
            throw Failure.unreadable
        }
        switch code {
        case kAudioFileMP3Type: return "MP3"
        case kAudioFileFLACType: return "FLAC"
        case kAudioFileWAVEType: return "WAV"
        case kAudioFileAAC_ADTSType: return "AAC (ADTS)"
        case kAudioFileM4AType: return "M4A"
        case kAudioFileMPEG4Type: return "MPEG-4"
        case kAudioFileAIFFType, kAudioFileAIFCType: return "AIFF"
        case kAudioFileCAFType: return "CAF"
        default: return fourCC(code)
        }
    }

    private static func codecName(_ code: UInt32) -> String {
        switch code {
        case kAudioFormatAppleLossless: "Apple Lossless (ALAC)"
        case kAudioFormatLinearPCM: "Linear PCM"
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatMPEG4AAC: "AAC"
        default: fourCC(code)
        }
    }

    private static func fourCC(_ code: UInt32) -> String {
        let bytes = (0..<4).map { UInt8(truncatingIfNeeded: code >> ((3 - $0) * 8)) }
        guard bytes.allSatisfy({ (32..<127).contains($0) }) else { return String(format: "0x%08X", code) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    static func fingerprint(_ url: URL, maximumBytes: Int64? = nil) throws -> (String, Int64) {
        // The final component must remain a regular file even if it changes after validation.
        guard url.isFileURL else { throw Failure.unreadable }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw Failure.unreadable }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var fileInfo = stat()
        guard fstat(descriptor, &fileInfo) == 0, (fileInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw Failure.unreadable
        }
        var hash = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            count += Int64(chunk.count)
            if let maximumBytes, count > maximumBytes { throw Failure.unreadable }
            hash.update(data: chunk)
        }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }

    struct LibraryTags: Sendable {
        let album: AlbumTags
        let descriptive: DescriptiveTags
        let credits: MetadataValues
    }

    static func readLibraryTags(in asset: AVURLAsset) async throws -> LibraryTags {
        let items = try await asset.load(.metadata)
        let genre = await descriptiveValue(
            in: items, ids: [.iTunesMetadataUserGenre, .id3MetadataContentType],
            parse: DescriptiveTags.genreName)
        let year = await descriptiveValue(
            in: items, ids: [.iTunesMetadataReleaseDate, .id3MetadataReleaseTime],
            parse: DescriptiveTags.year(from:))
        let credits = try await readCredits(in: items)
        return await LibraryTags(
            album: albumTags(in: items), descriptive: DescriptiveTags(genre: genre, releaseYear: year),
            credits: credits)
    }

    static func readCredits(in items: [AVMetadataItem]) async throws -> MetadataValues {
        let identifiers: [(MetadataField, [AVMetadataIdentifier])] = [
            (.composer, [.iTunesMetadataComposer, .id3MetadataComposer]),
            (.songwriter, [.id3MetadataLyricist]),
            (.performer, [.iTunesMetadataPerformer, .id3MetadataLeadPerformer]),
            (.producer, [.iTunesMetadataProducer, .quickTimeMetadataProducer]),
            (.label, [.iTunesMetadataRecordCompany, AVMetadataIdentifier(rawValue: "id3/TPUB")]),
            (.copyright, [.iTunesMetadataCopyright, .id3MetadataCopyright, .commonIdentifierCopyrights]),
            (.bpm, [.iTunesMetadataBeatsPerMin, .id3MetadataBeatsPerMinute]),
            (.musicalKey, [.id3MetadataInitialKey]),
        ]
        var values: [MetadataField: String] = [:]
        for (field, ids) in identifiers {
            lookup: for id in ids {
                for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                    var raw = try? await item.load(.stringValue)
                    if raw == nil, field == .bpm {
                        raw = try? await item.load(.numberValue)?.stringValue
                    }
                    if let raw, let value = field.normalized(raw) {
                        values[field] = value
                        break lookup
                    }
                }
            }
        }
        return try MetadataValues(values)
    }

    private static func descriptiveValue<Value>(
        in items: [AVMetadataItem], ids: [AVMetadataIdentifier],
        parse: (String) -> Value?
    ) async -> Value? {
        for id in ids {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                if let raw = try? await item.load(.stringValue), let value = parse(raw) { return value }
            }
        }
        return nil
    }

    static func albumTags(in items: [AVMetadataItem]) async -> AlbumTags {
        var albumArtist: String?
        for id in [AVMetadataIdentifier.iTunesMetadataAlbumArtist, .id3MetadataBand] {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                // Release identity must not use a truncated artist name.
                if let raw = try? await item.load(.stringValue), let valid = AlbumTags(artist: raw).artist {
                    albumArtist = valid
                    break
                }
            }
            if albumArtist != nil { break }
        }
        let disc = await number(in: items, iTunes: .iTunesMetadataDiscNumber, id3: .id3MetadataPartOfASet)
        let track = await number(in: items, iTunes: .iTunesMetadataTrackNumber, id3: .id3MetadataTrackNumber)
        return AlbumTags(artist: albumArtist, disc: disc, track: track)
    }

    private static func number(in items: [AVMetadataItem], iTunes: AVMetadataIdentifier, id3: AVMetadataIdentifier)
        async -> UInt16?
    {
        for id in [iTunes, id3] {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id) {
                if let value = try? await item.load(.stringValue), let parsed = AlbumTags.number(from: value) {
                    return parsed
                }
                if id == iTunes, let bytes = try? await item.load(.dataValue),
                    let parsed = AlbumTags.number(from: bytes)
                {
                    return parsed
                }
            }
        }
        return nil
    }

    @concurrent
    static func refreshLibraryTags(for tracks: [Track], storage: LibraryStorage) async throws -> [UUID: LibraryTags] {
        try await scanOwnedTags(tracks, storage: storage) { url in
            try await readLibraryTags(in: LocalAudioAsset.open(url))
        }
    }

    @concurrent
    static func refreshReplayGainTags(for tracks: [Track], storage: LibraryStorage) async throws -> [UUID:
        ReplayGainTags]
    {
        try await scanOwnedTags(tracks, storage: storage) { url in
            try ReplayGainTags.read(from: url)
        }
    }

    /// Read only UUID-owned regular files; nil metadata is retriable, whereas an empty tag set is a completed scan.
    @concurrent
    private static func scanOwnedTags<Tag: Sendable>(
        _ tracks: [Track], storage: LibraryStorage, read: @Sendable (URL) async throws -> Tag
    ) async throws -> [UUID: Tag] {
        var updates: [UUID: Tag] = [:]
        for track in tracks {
            try Task.checkCancellation()
            guard let url = storage.readableAudioURL(for: track),
                let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                Int64(size) == track.byteCount
            else { continue }
            updates[track.id] = try? await read(url)
        }
        return updates
    }

    private static func text(_ id: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first,
            let raw = try? await item.load(.stringValue)
        else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(1024))
    }

    private static func saveThumbnail(_ metadata: [AVMetadataItem], to url: URL) async -> Bool {
        guard
            let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
                .first,
            let data = try? await item.load(.dataValue), !data.isEmpty, data.count <= 16 * 1024 * 1024,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
                ] as CFDictionary),
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(
            destination, thumbnail, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        if CGImageDestinationFinalize(destination) { return true }
        try? FileManager.default.removeItem(at: url)
        return false
    }
}

struct ImportReport {
    var total: Int?
    var imported = 0
    var duplicates = 0
    var unsupported = 0
    var failed = 0
    var cancelled = 0
    var incompleteScan = false
    var limitReached = false
    var firstFailure: String?

    var processed: Int { imported + duplicates + unsupported + failed }
}
