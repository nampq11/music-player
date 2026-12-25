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

    /// Reject traversal in the original relative representation before Foundation normalizes it.
    public static func hasSafePath(_ url: URL) -> Bool {
        let absolute = url.absoluteURL.path
        guard url.isFileURL, absolute.hasPrefix("/") else { return false }
        let rawParts = url.relativePath.split(separator: "/")
        let absoluteParts = absolute.split(separator: "/")
        let urlParts = url.pathComponents
        return !urlParts.contains(".") && !urlParts.contains("..")
            && !rawParts.contains(".") && !rawParts.contains("..")
            && !absoluteParts.contains(".") && !absoluteParts.contains("..")
    }

    private static func pathParts(_ url: URL) throws -> [String] {
        guard hasSafePath(url) else { throw CatalogError.invalidIndex }
        // Use filesystem components, independent of URL directory trailing separators or relative bases.
        return url.absoluteURL.path.split(separator: "/").map(String.init)
    }

    private static func sameComponent(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Recheck the original path and, inside the file coordinator, its readable path. A directory
    /// may have changed since discovery; do not follow a newly introduced symbolic-link ancestor.
    public func validateFile(at readable: URL) throws {
        let path = try Self.pathParts(readable)
        if let folder {
            let prefix = try Self.pathParts(folder)
            var directory = folder
            let relative: ArraySlice<String>
            if path.count > prefix.count, path.starts(with: prefix, by: Self.sameComponent) {
                relative = path.dropFirst(prefix.count)
            } else {
                // Darwin may represent one system directory as /var/... or /private/var/....
                // Standardization alone is not authorization: retain the raw descendant components
                // and attest that the alternative root is the same directory, not a relocated item.
                let standardPath = try Self.pathParts(readable.standardizedFileURL)
                let standardPrefix = try Self.pathParts(folder.standardizedFileURL)
                guard standardPath.count > standardPrefix.count,
                    standardPath.starts(with: standardPrefix, by: Self.sameComponent)
                else {
                    throw CatalogError.invalidIndex
                }
                relative = standardPath.dropFirst(standardPrefix.count)
                guard path.count >= relative.count,
                    path.suffix(relative.count).elementsEqual(relative, by: Self.sameComponent)
                else {
                    throw CatalogError.invalidIndex
                }
                let alternative = URL(
                    fileURLWithPath: "/" + path.dropLast(relative.count).joined(separator: "/"), isDirectory: true)
                guard try Self.attributes(folder).isDirectory == true,
                    try Self.attributes(alternative).isDirectory == true
                else { throw CatalogError.invalidIndex }
                var relationship = FileManager.URLRelationship.other
                try FileManager.default.getRelationship(&relationship, ofDirectoryAt: folder, toItemAt: alternative)
                guard relationship == .same else { throw CatalogError.invalidIndex }
                directory = alternative
            }
            for component in relative.dropLast() {
                guard try Self.attributes(directory).isDirectory == true else { throw CatalogError.invalidIndex }
                directory.appendPathComponent(component, isDirectory: true)
            }
            guard try Self.attributes(directory).isDirectory == true else { throw CatalogError.invalidIndex }
        }
        guard try Self.attributes(readable).isRegularFile == true else { throw CatalogError.invalidIndex }
    }

    fileprivate static func attributes(_ url: URL) throws -> URLResourceValues {
        guard hasSafePath(url) else { throw CatalogError.invalidIndex }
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
