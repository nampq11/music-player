import AVFoundation
import CoreMedia
import Foundation
import Observation
import PlayerCore

@MainActor
@Observable
final class LibraryStore {
    private(set) var tracks: [Track] = []
    private(set) var isImporting = false
    var errorMessage: String?

    private var rootURL: URL?
    private let fileManager = FileManager.default

    init() {
        do {
            let root = try fileManager.url(for: .applicationSupportDirectory,
                                           in: .userDomainMask,
                                           appropriateFor: nil, create: true)
                .appendingPathComponent("MusicPlayer", isDirectory: true)
            try fileManager.createDirectory(at: root.appendingPathComponent("Music"),
                                            withIntermediateDirectories: true)
            rootURL = root
            let index = root.appendingPathComponent("library.json")
            if fileManager.fileExists(atPath: index.path) {
                tracks = try JSONDecoder().decode([Track].self, from: Data(contentsOf: index))
                guard tracks.allSatisfy(\.hasSafeFileName) else {
                    throw LibraryError.invalidIndex
                }
            }
        } catch {
            rootURL = nil
            tracks = []
            errorMessage = "Unable to open the library: \(error.localizedDescription)"
        }
    }

    func fileURL(for track: Track) -> URL? {
        guard track.hasSafeFileName else { return nil }
        return rootURL?.appendingPathComponent("Music").appendingPathComponent(track.fileName)
    }

    func importFiles(_ urls: [URL]) async {
        guard !isImporting else { return }
        guard let rootURL else {
            errorMessage = "Library storage is unavailable."
            return
        }
        isImporting = true
        defer { isImporting = false }

        var failures: [String] = []
        for url in urls {
            do {
                let track = try await AudioImport.copy(url, into: rootURL.appendingPathComponent("Music"))
                do {
                    let updated = tracks + [track]
                    try save(updated, at: rootURL)
                    tracks = updated
                } catch {
                    if let copied = fileURL(for: track) {
                        try? fileManager.removeItem(at: copied)
                    }
                    throw error
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        }
    }

    private func save(_ tracks: [Track], at root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tracks).write(to: root.appendingPathComponent("library.json"),
                                        options: .atomic)
    }
}

private enum LibraryError: LocalizedError {
    case invalidIndex
    case unsupportedFile
    case unreadableAudio

    var errorDescription: String? {
        switch self {
        case .invalidIndex: "The library contains an invalid file reference."
        case .unsupportedFile: "This audio format is not supported."
        case .unreadableAudio: "This file does not contain readable, playable audio."
        }
    }
}

private enum AudioImport {
    static func copy(_ source: URL, into directory: URL) async throws -> Track {
        // File access and copying can be slow, particularly for Files providers.
        try await Task.detached(priority: .userInitiated) {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }

            let ext = source.pathExtension.lowercased()
            guard ["mp3", "flac", "m4a", "wav", "aif", "aiff", "caf", "aac", "alac"].contains(ext)
            else { throw LibraryError.unsupportedFile }

            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw LibraryError.unsupportedFile
            }

            let id = UUID()
            let fileName = "\(id.uuidString).\(ext)"
            let destination = directory.appendingPathComponent(fileName)
            do {
                try FileManager.default.copyItem(at: source, to: destination)

                let asset = AVURLAsset(url: destination)
                let playable = try await asset.load(.isPlayable)
                let protected = try await asset.load(.hasProtectedContent)
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                let duration = try await asset.load(.duration).seconds
                guard playable, !protected, let audioTrack = audioTracks.first,
                      duration.isFinite, duration > 0 else {
                    throw LibraryError.unreadableAudio
                }

                let metadata = (try? await asset.load(.commonMetadata)) ?? []
                let title = await text(.commonIdentifierTitle, in: metadata)
                let artist = await text(.commonIdentifierArtist, in: metadata)
                let album = await text(.commonIdentifierAlbumName, in: metadata)
                let formats = (try? await audioTrack.load(.formatDescriptions)) ?? []
                let sampleRate = formats.first.flatMap {
                    CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate
                }
                let fileSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

                return Track(
                    id: id, fileName: fileName,
                    title: title ?? source.deletingPathExtension().lastPathComponent,
                    artist: artist ?? "Unknown artist",
                    album: album ?? "Unknown album",
                    duration: duration, format: ext.uppercased(),
                    byteCount: Int64(fileSize), sampleRate: sampleRate
                )
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
        }.value
    }

    private static func text(_ identifier: AVMetadataIdentifier, in metadata: [AVMetadataItem]) async -> String? {
        let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first
        guard let item, let value = try? await item.load(.stringValue),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
