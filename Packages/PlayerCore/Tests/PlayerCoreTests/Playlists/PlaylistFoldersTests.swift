import Foundation
import Testing

@testable import PlayerCore

@Test func folderMovesReorderSiblingsAndPromoteContentsWithoutChangingPlaybackReferences() throws {
    var catalog = LibraryCatalog()
    let song = catalogTrack()
    try catalog.insert(song)
    let first = try catalog.createFolder(named: "First")
    let group = try catalog.createFolder(named: "Group")
    let child = try catalog.createFolder(named: "Child", in: group)
    let nested = try catalog.createFolder(named: "Nested", in: child)
    let last = try catalog.createFolder(named: "Last")
    try catalog.createPlaylist(named: "Day", in: group)
    let day = try #require(catalog.playlists.first?.id)
    try catalog.createPlaylist(named: "Night")
    let night = try #require(catalog.playlists.last?.id)
    try catalog.movePlaylist(night, toFolder: child)
    for id in [day, night] { try catalog.addTrack(song.id, to: id) }
    try catalog.setPinned(true, target: .playlist(day))
    try catalog.toggleFavorite(song.id)
    catalog.recordPlay(song.id)
    let original = catalog

    #expect(throws: PlaylistFolderError.duplicateName) { try catalog.renameFolder(group, to: " FIRST ") }
    #expect(throws: PlaylistFolderError.invalidName) { try catalog.createFolder(named: "Bad\nname") }
    #expect(throws: CatalogError.notFound) { try catalog.createFolder(named: "No parent", in: UUID()) }
    #expect(throws: PlaylistFolderError.invalidMove) { try catalog.moveFolder(group, into: nested) }
    #expect(throws: PlaylistFolderError.invalidMove) { try catalog.moveFolder(group, into: group) }
    #expect(throws: CatalogError.notFound) { try catalog.moveFolder(child, into: UUID()) }
    #expect(throws: CatalogError.notFound) { try catalog.movePlaylist(day, toFolder: UUID()) }
    #expect(throws: CatalogError.notFound) { try catalog.createPlaylist(named: "No parent", in: UUID()) }
    catalog.reorderFolders(in: nil, fromOffsets: IndexSet(integer: 99), toOffset: 0)
    #expect(catalog == original)

    try catalog.renameFolder(group, to: " Weekends ")
    #expect(catalog.folders.first { $0.id == group }?.name == "Weekends")
    try catalog.moveFolder(group, into: first)
    #expect(catalog.folders(in: first).map(\.id) == [group])
    #expect(catalog.excludedFolderDestinations(for: first) == [first, group, child, nested])
    try catalog.moveFolder(group, into: nil)
    #expect(catalog.folders(in: nil).map(\.id) == [first, last, group])
    catalog.reorderFolders(in: nil, fromOffsets: IndexSet(integer: 2), toOffset: 1)
    #expect(catalog.folders(in: nil).map(\.id) == [first, group, last])
    try catalog.deleteFolder(child)
    #expect(catalog.folders(in: group).map(\.id) == [nested])
    #expect(catalog.playlists.map(\.folderID) == [group, group])
    try catalog.movePlaylist(night, toFolder: nested)
    try catalog.deleteFolder(group)
    #expect(catalog.folders(in: nil).map(\.id) == [first, nested, last])
    #expect(catalog.playlists.map(\.folderID) == [nil, nested])
    try catalog.movePlaylist(night, toFolder: nil)
    #expect(catalog.playlists.map(\.id) == [day, night] && catalog.playlists.allSatisfy { $0.folderID == nil })
    #expect(catalog.playlists.map(\.trackIDs) == [[song.id], [song.id]])
    #expect(catalog.tracks == original.tracks && catalog.pins == original.pins)
    #expect(catalog.favoriteIDs == original.favoriteIDs && catalog.history == original.history)
    #expect(try JSONDecoder().decode(LibraryCatalog.self, from: JSONEncoder().encode(catalog)) == catalog)
}

@Test func folderCatalogMigratesFlatPlaylistsAndRejectsConflictingIDsCyclesAndDanglingReferences() throws {
    var old = LibraryCatalog()
    try old.createPlaylist(named: "Existing")
    let playlist = try #require(old.playlists.first)
    try old.setPinned(true, target: .playlist(playlist.id))
    var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
    json.removeValue(forKey: "folders")
    json["version"] = 1
    json["playlists"] = [["id": playlist.id.uuidString, "name": playlist.name, "trackIDs": []]] as [[String: Any]]
    func reading(_ folders: [[String: String]]? = nil, playlistFolder: UUID? = nil) throws -> LibraryCatalog {
        var copy = json
        copy["folders"] = folders
        if let playlistFolder {
            copy["playlists"] =
                [
                    [
                        "id": playlist.id.uuidString, "name": playlist.name, "trackIDs": [],
                        "folderID": playlistFolder.uuidString,
                    ]
                ] as [[String: Any]]
        }
        return try JSONDecoder().decode(LibraryCatalog.self, from: JSONSerialization.data(withJSONObject: copy))
    }
    #expect(try reading() == old)
    let a = UUID()
    let b = UUID()
    let top = ["id": a.uuidString, "name": "Top"]
    let below = ["id": b.uuidString, "name": "Below", "parentID": a.uuidString]
    #expect(try reading([below, top], playlistFolder: b).playlists.first?.folderID == b)
    let invalids = [
        [top, top], [top, ["id": b.uuidString, "name": "tOP"]], [top, ["id": b.uuidString, "name": "\n"]],
        [top.merging(["parentID": a.uuidString]) { _, new in new }], [below],
        [below, top.merging(["parentID": b.uuidString]) { _, new in new }],
        [["id": playlist.id.uuidString, "name": "Playlist ID collision"]],
    ]
    for folders in invalids {
        #expect(throws: CatalogError.invalidIndex) { try reading(folders) }
    }
    #expect(throws: CatalogError.invalidIndex) { try reading([], playlistFolder: a) }
}

@Test func folderHierarchyValidationUsesNoRecursionForDeepParentChains() {
    var folders: [PlaylistFolder] = []
    for i in 0..<2_000 {
        folders.append(PlaylistFolder(id: UUID(), name: "Folder \(i)", parentID: folders.last?.id))
    }
    #expect(PlaylistFolder.isValidHierarchy(Array(folders.reversed()), playlists: []))
    let root = folders[0]
    folders[0] = PlaylistFolder(id: root.id, name: root.name, parentID: folders.last?.id)
    #expect(!PlaylistFolder.isValidHierarchy(folders, playlists: []))
}
