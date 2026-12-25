import AVFoundation
import AudioToolbox
import CryptoKit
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

    private enum Failure: LocalizedError {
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

    static func prepare(_ source: URL, storage: LibraryStorage) async throws -> Track {
        let worker = Task.detached(priority: .userInitiated) {
            let ext = source.pathExtension.lowercased()
            guard source.isFileURL,
                ["mp3", "flac", "wav", "wave", "aac", "m4a", "alac", "aiff", "aif", "caf"].contains(ext)
            else { throw Failure.unsupported }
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
                let albumTags = try? await readAlbumTags(in: asset)
                let descs = (try? await stream.load(.formatDescriptions)) ?? []
                let asbd = descs.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
                let rate = asbd?.mSampleRate
                let channelCount = Int(asbd?.mChannelsPerFrame ?? 0)
                let bits = Int(asbd?.mBitsPerChannel ?? 0)
                let (digest, size) = try fingerprint(url)
                let artwork = await saveThumbnail(metadata, to: artworkURL)
                let replayGain = try? ReplayGainTags.read(from: url)
                try Task.checkCancellation()
                return Track(
                    id: id, fileName: url.lastPathComponent,
                    title: title ?? source.deletingPathExtension().lastPathComponent,
                    artist: artist ?? "Unknown artist", album: album ?? "Unknown album",
                    duration: duration, format: container, byteCount: size,
                    sampleRate: rate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                    codec: asbd.map { codecName($0.mFormatID) },
                    channels: channelCount > 0 ? channelCount : nil, bitDepth: bits > 0 ? bits : nil,
                    contentHash: digest, artworkAvailable: artwork, albumTags: albumTags, replayGain: replayGain)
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
    private static func copyFromProvider(_ source: URL, id: UUID, ext: String, storage: LibraryStorage) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var coordinatorError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinatorError) { readable in
            result = Result { try storage.copyOriginal(at: readable, to: id, fileExtension: ext) }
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

    private static func fingerprint(_ url: URL) throws -> (String, Int64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
            count += Int64(chunk.count)
        }
        return (hash.finalize().map { String(format: "%02x", $0) }.joined(), count)
    }

    static func readAlbumTags(in asset: AVURLAsset) async throws -> AlbumTags {
        let items = try await asset.load(.metadata)
        return await albumTags(in: items)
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
    static func refreshAlbumTags(for tracks: [Track], storage: LibraryStorage) async throws -> [UUID: AlbumTags] {
        try await scanOwnedTags(tracks, storage: storage) { url in
            try await readAlbumTags(in: LocalAudioAsset.open(url))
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
            guard let url = storage.readableAudioURL(for: track) else { continue }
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
