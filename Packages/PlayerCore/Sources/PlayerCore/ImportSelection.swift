import Foundation

/// A picker-selected file, or a file discovered within a picker-selected directory.
public struct ImportSource: Sendable {
    public let url: URL
    public let folder: URL?

    public init(_ url: URL, folder: URL? = nil) {
        self.url = url
        self.folder = folder
    }

    public var hasSupportedExtension: Bool {
        ["mp3", "flac", "wav", "wave", "aac", "m4a", "alac", "aiff", "aif", "caf"]
            .contains(url.pathExtension.lowercased())
    }

    /// Recheck the original path and, inside the file coordinator, its readable path. A directory
    /// may have changed since discovery; do not follow a newly introduced symbolic-link ancestor.
    public func validateFile(at readable: URL) throws {
        guard readable.isFileURL, !readable.pathComponents.contains("."), !readable.pathComponents.contains("..")
        else { throw CatalogError.invalidIndex }
        if let folder {
            let path = readable.pathComponents
            let prefix = folder.pathComponents
            guard path.count > prefix.count, path.starts(with: prefix) else { throw CatalogError.invalidIndex }
            var directory = folder
            for component in path.dropFirst(prefix.count).dropLast() {
                guard try Self.attributes(directory).isDirectory == true else { throw CatalogError.invalidIndex }
                directory.appendPathComponent(component, isDirectory: true)
            }
            guard try Self.attributes(directory).isDirectory == true else { throw CatalogError.invalidIndex }
        }
        guard try Self.attributes(readable).isRegularFile == true else { throw CatalogError.invalidIndex }
    }

    fileprivate static func attributes(_ url: URL) throws -> URLResourceValues {
        guard url.isFileURL, !url.pathComponents.contains("."), !url.pathComponents.contains("..")
        else { throw CatalogError.invalidIndex }
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [
            .isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey,
        ])
        guard values.isSymbolicLink == false else { throw CatalogError.invalidIndex }
        return values
    }
}

/// Only counts and a bounded list of selected URLs are kept during discovery, never media bytes.
public struct ImportSelection: Sendable {
    public static let entryLimit = 25_000
    public private(set) var files: [ImportSource] = []
    public private(set) var unsupported = 0
    public private(set) var failed = 0
    public private(set) var limitReached = false
    private let limit: Int
    private var visited = 0

    public init() { limit = Self.entryLimit }

    init(limit: Int) { self.limit = limit }

    public var total: Int { files.count + unsupported + failed }

    /// Called while the selected root's security scope is open.
    public mutating func scan(_ selection: URL) {
        guard !Task.isCancelled, !limitReached else { return }
        guard visited < limit else {
            limitReached = true
            return
        }
        visited += 1
        do {
            let kind = try ImportSource.attributes(selection)
            if kind.isDirectory == true && kind.isPackage != true {
                scanFolder(selection)
            } else {
                addFile(ImportSource(selection), kind: kind)
            }
        } catch {
            failed += 1
        }
    }

    public mutating func recordUnreadableSelection() {
        guard !Task.isCancelled, !limitReached else { return }
        guard visited < limit else {
            limitReached = true
            return
        }
        visited += 1
        failed += 1
    }

    private mutating func addFile(_ file: ImportSource, kind: URLResourceValues) {
        if kind.isRegularFile == true && file.hasSupportedExtension {
            files.append(file)
        } else {
            unsupported += 1
        }
    }

    private mutating func scanFolder(_ folder: URL) {
        var errors = 0
        let budget = limit - visited
        guard
            let children = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    errors += 1
                    return !Task.isCancelled && errors <= budget
                })
        else {
            failed += 1
            return
        }

        var inspected = 0
        // DirectoryEnumerator does not follow symbolic links. Explicitly prune an entry that
        // cannot be verified as a directory as well, including any provider errors.
        while !Task.isCancelled, let child = children.nextObject() as? URL {
            guard inspected + errors < budget else {
                limitReached = true
                break
            }
            inspected += 1
            do {
                let kind = try ImportSource.attributes(child)
                if kind.isPackage == true {
                    children.skipDescendants()
                } else if kind.isDirectory != true {
                    children.skipDescendants()
                    addFile(ImportSource(child, folder: folder), kind: kind)
                }
            } catch {
                children.skipDescendants()
                failed += 1
            }
        }

        failed += min(errors, max(0, budget - inspected))
        if inspected + errors > budget { limitReached = true }
        visited += min(budget, inspected + errors)
    }
}
