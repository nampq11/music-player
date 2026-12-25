import Foundation
import PlayerCore

enum SelectedFileError: Error { case invalid, tooLarge }

/// Security-scoped, coordinated, bounded reads for user-selected metadata files.
enum SelectedFileRead {
    static func read(_ source: URL, maximumBytes: Int) throws -> Data {
        guard ImportSource.hasSafePath(source) else { throw SelectedFileError.invalid }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard try URL(fileURLWithPath: source.path).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else {
            throw SelectedFileError.invalid
        }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            result = Result {
                let info = try URL(fileURLWithPath: readable.path).resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                ])
                guard ImportSource.hasSafePath(readable), info.isRegularFile == true, info.isSymbolicLink == false,
                    let count = info.fileSize, count > 0
                else { throw SelectedFileError.invalid }
                guard count <= maximumBytes else { throw SelectedFileError.tooLarge }
                let file = try FileHandle(forReadingFrom: readable)
                defer { try? file.close() }
                var bytes = Data()
                bytes.reserveCapacity(count)
                while let part = try file.read(upToCount: min(64 * 1024, count - bytes.count + 1)), !part.isEmpty {
                    try Task.checkCancellation()
                    bytes.append(part)
                    guard bytes.count <= count else { throw SelectedFileError.invalid }
                }
                guard bytes.count == count else { throw SelectedFileError.invalid }
                return bytes
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw SelectedFileError.invalid }
        return try result.get()
    }
}
