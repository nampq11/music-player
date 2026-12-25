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
        do {
            return try SelectedFileRead.read(source, maximumBytes: LibraryBackup.maxFileBytes)
        } catch SelectedFileError.invalid {
            throw BackupError.invalid
        } catch SelectedFileError.tooLarge {
            throw BackupError.tooLarge
        }
    }
}
