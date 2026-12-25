import CryptoKit
import Foundation
import PlayerCore

enum BackupFiles {
    @concurrent
    static func export(catalog: LibraryCatalog, order: SongOrder, storage: LibraryStorage) async throws -> Data {
        let backup = try LibraryBackup(catalog: catalog, songOrder: order) { track in
            try fingerprint(track, storage: storage)
        }
        try Task.checkCancellation()
        return try backup.encoded(checksum: checksum)
    }

    @concurrent
    static func preview(_ source: URL, catalog: LibraryCatalog, storage: LibraryStorage) async throws
        -> LibraryBackup.Preview
    {
        let bytes = try readSelection(source)
        let backup = try LibraryBackup(reading: bytes, checksum: checksum)
        return try backup.preview(in: catalog) { track in try fingerprint(track, storage: storage) }
    }

    private static func checksum(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func fingerprint(_ track: Track, storage: LibraryStorage) throws -> LibraryBackup.Fingerprint? {
        guard let url = storage.readableAudioURL(for: track) else { return nil }
        return try AudioImport.fingerprint(url)
    }

    private static func readSelection(_ source: URL) throws -> Data {
        guard source.isFileURL else { throw BackupError.invalid }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw BackupError.invalid
        }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            result = Result {
                let info = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false, let count = info.fileSize, count > 0
                else { throw BackupError.invalid }
                guard count <= LibraryBackup.maxFileBytes else { throw BackupError.tooLarge }
                let file = try FileHandle(forReadingFrom: readable)
                defer { try? file.close() }
                var bytes = Data()
                bytes.reserveCapacity(count)
                while let part = try file.read(upToCount: min(64 * 1024, count - bytes.count + 1)), !part.isEmpty {
                    try Task.checkCancellation()
                    bytes.append(part)
                    guard bytes.count <= count else { throw BackupError.invalid }
                }
                guard bytes.count == count else { throw BackupError.invalid }
                return bytes
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw BackupError.invalid }
        return try result.get()
    }
}
