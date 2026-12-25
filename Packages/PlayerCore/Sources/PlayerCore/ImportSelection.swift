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
        let values = try fresh.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
        guard values.isSymbolicLink == false else { throw CatalogError.invalidIndex }
        return values
    }

    /// Package metadata describes directories; requesting it for every regular audio file is unnecessary.
    fileprivate static func isPackage(_ directory: URL) throws -> Bool {
        var fresh = directory
        fresh.removeAllCachedResourceValues()
        return try fresh.resourceValues(forKeys: [.isPackageKey]).isPackage == true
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
        guard visitSelection() else { return }
        do {
            let kind = try ImportSource.attributes(selection)
            if kind.isDirectory == true, try !ImportSource.isPackage(selection) {
                scanFolder(selection)
            } else {
                addFile(ImportSource(selection), kind: kind)
            }
        } catch {
            failed += 1
        }
    }

    public mutating func recordUnreadableSelection() {
        if visitSelection() { failed += 1 }
    }

    private mutating func visitSelection() -> Bool {
        guard !Task.isCancelled, !limitReached else { return false }
        guard visited < limit else {
            limitReached = true
            return false
        }
        visited += 1
        return true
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
                if kind.isDirectory == true {
                    // Foundation defines skipDescendants for subdirectories, not ordinary file entries.
                    if try ImportSource.isPackage(child) { children.skipDescendants() }
                } else {
                    addFile(ImportSource(child, folder: folder), kind: kind)
                }
            } catch {
                // The enumerator never follows symbolic links. Prune a rejected potential directory,
                // without asking the enumerator to skip descendants of a known leaf.
                let kind = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if kind?.isSymbolicLink != true && kind?.isDirectory != false { children.skipDescendants() }
                failed += 1
            }
        }

        failed += min(errors, max(0, budget - inspected))
        if inspected + errors > budget { limitReached = true }
        visited += min(budget, inspected + errors)
    }
}
