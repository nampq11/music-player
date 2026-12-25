import Foundation

/// Folder and playlist IDs describe library organization, never filesystem locations.
public struct PlaylistFolder: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var name: String
    public fileprivate(set) var parentID: UUID?

    static let countLimit = 10_000

    /// Walking from the roots bounds verification to one visit per folder, even for an untrusted deep chain.
    static func isValidHierarchy(_ folders: [Self], playlists: [Playlist]) -> Bool {
        guard !folders.isEmpty else { return playlists.allSatisfy { $0.folderID == nil } }
        guard folders.count <= countLimit else { return false }
        let ids = Set(folders.map(\.id))
        guard ids.count == folders.count,
            ids.isDisjoint(with: playlists.lazy.map(\.id)),
            folders.allSatisfy({ LibraryCatalog.isValidName($0.name) && $0.name.utf8.count <= 4096 }),
            Set(folders.map { LibraryCatalog.nameKey($0.name) }).count == folders.count,
            playlists.allSatisfy({ $0.folderID.map(ids.contains) ?? true })
        else { return false }
        return subfolders(in: folders, below: nil).count == folders.count
    }

    fileprivate static func subfolders(in folders: [Self], below parent: UUID?) -> [UUID] {
        let children = Dictionary(grouping: folders, by: \.parentID)
        var result = children[parent]?.map(\.id) ?? []
        var offset = 0
        while offset < result.count {
            if let next = children[result[offset]] { result.append(contentsOf: next.map(\.id)) }
            offset += 1
        }
        return result
    }
}

public enum PlaylistFolderError: LocalizedError {
    case invalidName, duplicateName, invalidMove, tooMany

    public var errorDescription: String? {
        switch self {
        case .invalidName: "Enter a folder name of 1 to 100 characters without control characters."
        case .duplicateName: "A playlist folder with this name already exists."
        case .invalidMove: "A folder cannot move into itself or one of its subfolders."
        case .tooMany: "This library already has 10,000 playlist folders."
        }
    }
}

extension LibraryCatalog {
    public func folders(in parentID: UUID?) -> [PlaylistFolder] { folders.filter { $0.parentID == parentID } }

    /// Excludes the whole subtree, including the moving folder itself.
    public func excludedFolderDestinations(for id: UUID) -> Set<UUID> {
        var blocked = Set(PlaylistFolder.subfolders(in: folders, below: id))
        blocked.insert(id)
        return blocked
    }

    @discardableResult
    public mutating func createFolder(named name: String, in parentID: UUID? = nil) throws -> UUID {
        try requireFolder(parentID)
        guard folders.count < PlaylistFolder.countLimit else { throw PlaylistFolderError.tooMany }
        let folder = PlaylistFolder(id: UUID(), name: try folderName(name, excluding: nil), parentID: parentID)
        folders.append(folder)
        return folder.id
    }

    public mutating func renameFolder(_ id: UUID, to proposed: String) throws {
        let index = try folderIndex(id)
        folders[index].name = try folderName(proposed, excluding: id)
    }

    public mutating func movePlaylist(_ id: UUID, toFolder parentID: UUID?) throws {
        try requireFolder(parentID)
        let index = try playlistIndex(id)
        playlists[index].folderID = parentID
    }

    public mutating func moveFolder(_ id: UUID, into parentID: UUID?) throws {
        let index = try folderIndex(id)
        try requireFolder(parentID)
        guard folders[index].parentID != parentID else { return }
        if let parentID, excludedFolderDestinations(for: id).contains(parentID) {
            throw PlaylistFolderError.invalidMove
        }
        var folder = folders.remove(at: index)
        folder.parentID = parentID
        folders.append(folder)
    }

    public mutating func reorderFolders(in parentID: UUID?, fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let slots = folders.indices.filter { folders[$0].parentID == parentID }
        let ordered = slots.map { folders[$0] }.moved(fromOffsets: offsets, toOffset: destination)
        for (index, folder) in zip(slots, ordered) { folders[index] = folder }
    }

    /// Promote direct children in-place. Descendants and playlist contents retain their stable IDs.
    public mutating func deleteFolder(_ id: UUID) throws {
        let index = try folderIndex(id)
        let parent = folders[index].parentID
        let children = folders(in: id).map { child in
            var promoted = child
            promoted.parentID = parent
            return promoted
        }
        var remaining: [PlaylistFolder] = []
        for folder in folders {
            if folder.id == id {
                remaining.append(contentsOf: children)
            } else if folder.parentID != id {
                remaining.append(folder)
            }
        }
        folders = remaining
        for index in playlists.indices where playlists[index].folderID == id { playlists[index].folderID = parent }
    }

    func requireFolder(_ id: UUID?) throws {
        if let id { _ = try folderIndex(id) }
    }

    private func folderIndex(_ id: UUID) throws -> Int {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { throw CatalogError.notFound }
        return i
    }

    private func folderName(_ proposed: String, excluding id: UUID?) throws -> String {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(name), name.utf8.count <= 4096 else { throw PlaylistFolderError.invalidName }
        let key = Self.nameKey(name)
        guard !folders.contains(where: { $0.id != id && Self.nameKey($0.name) == key }) else {
            throw PlaylistFolderError.duplicateName
        }
        return name
    }
}
