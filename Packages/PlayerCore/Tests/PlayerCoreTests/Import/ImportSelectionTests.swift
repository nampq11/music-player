import Foundation
import Testing

@testable import PlayerCore

@Test func folderDiscoveryKeepsOnlySupportedRegularFilesAndNeverFollowsLinks() throws {
    let files = FileManager.default
    let temporary = files.temporaryDirectory.standardizedFileURL.appendingPathComponent(
        UUID().uuidString, isDirectory: true)
    let root = temporary.appendingPathComponent("Selected", isDirectory: true)
    let nested = root.appendingPathComponent("Album", isDirectory: true)
    let other = temporary.appendingPathComponent("Outside", isDirectory: true)
    try files.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temporary) }
    try files.createDirectory(at: other, withIntermediateDirectories: true)
    let song = root.appendingPathComponent("First.wav")
    let second = nested.appendingPathComponent("Second.FLAC")
    let outside = other.appendingPathComponent("Private.wav")
    let hidden = root.appendingPathComponent(".Hidden", isDirectory: true)
    try files.createDirectory(at: hidden, withIntermediateDirectories: false)
    for file in [
        song, second, outside, root.appendingPathComponent("Readme.txt"),
        root.appendingPathComponent(".Hidden.wav"), hidden.appendingPathComponent("Skipped.wav"),
    ] {
        try Data([0, 0]).write(to: file)
    }
    try files.createSymbolicLink(at: root.appendingPathComponent("Link.wav"), withDestinationURL: outside)
    try files.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: other)

    var selection = ImportSelection()
    selection.scan(root)
    selection.scan(song)
    #expect(selection.total == 6)
    #expect(selection.unsupported == 1 && selection.failed == 2)
    #expect(selection.files.count == 3)
    #expect(Set(selection.files.map(\.url.lastPathComponent)) == ["First.wav", "Second.FLAC"])
    for file in selection.files { try file.validateFile(at: file.url) }

    let selected = try #require(selection.files.first { $0.url.lastPathComponent == "Second.FLAC" })
    #expect(throws: CatalogError.invalidIndex) { try selected.validateFile(at: outside) }
    let viaLink = URL(fileURLWithPath: root.path + "/Link/../Outside/Private.wav")
    #expect(throws: CatalogError.invalidIndex) { try selected.validateFile(at: viaLink) }
    try files.removeItem(at: nested)
    try files.createSymbolicLink(at: nested, withDestinationURL: other)
    // The same path could now name a regular file outside the selected folder.
    #expect(throws: CatalogError.invalidIndex) {
        try selected.validateFile(at: nested.appendingPathComponent("Private.wav"))
    }
    #expect(try Data(contentsOf: outside) == Data([0, 0]))

    var invalid = ImportSelection()
    invalid.scan(root.appendingPathComponent("Link"))
    invalid.scan(root.appendingPathComponent("Missing"))
    #expect(invalid.failed == 2 && invalid.files.isEmpty)
}

@Test func relativeFileURLsPreserveContainmentWithoutNormalizingAwayTraversal() throws {
    let manager = FileManager.default
    let parent = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: parent) }
    let folder = parent.appendingPathComponent("Selected", isDirectory: true)
    let nested = folder.appendingPathComponent("Album", isDirectory: true)
    let sibling = parent.appendingPathComponent("Selected-other", isDirectory: true)
    try manager.createDirectory(at: nested, withIntermediateDirectories: true)
    try manager.createDirectory(at: sibling, withIntermediateDirectories: true)
    let bytes = Data([0, 0])
    try bytes.write(to: folder.appendingPathComponent("First.wav"))
    try bytes.write(to: nested.appendingPathComponent("Second.wav"))
    let outside = sibling.appendingPathComponent("Outside.wav")
    try bytes.write(to: outside)
    let directoryURL = URL(fileURLWithPath: folder.path + "/", isDirectory: true)
    let relative = try #require(URL(string: "Album/Second.wav", relativeTo: directoryURL))
    let discovered = ImportSource(relative, folder: directoryURL)
    try discovered.validateFile(at: relative)
    try discovered.validateFile(at: nested.appendingPathComponent("Second.wav"))
    let dot = try #require(URL(string: "Album/../First.wav", relativeTo: directoryURL))
    #expect(!ImportSource.hasSafePath(dot))
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: dot) }
    let escaped = try #require(URL(string: "../Selected-other/Outside.wav", relativeTo: directoryURL))
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: escaped) }
    #expect(throws: CatalogError.invalidIndex) { try discovered.validateFile(at: outside) }
}

@Test func folderScanReportsItsBoundInsteadOfClaimingTheWholeTreeWasRead() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.standardizedFileURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    for index in 1...4 {
        try Data([0]).write(to: root.appendingPathComponent("Sample-\(index).wav"))
    }
    var selection = ImportSelection(limit: 3)
    selection.scan(root)
    #expect(selection.limitReached && selection.files.count == 2 && selection.total == 2)
    selection.scan(root.appendingPathComponent("Sample-4.wav"))
    #expect(selection.files.count == 2)
    var empty = ImportSelection()
    empty.scan(root.appendingPathComponent("Missing"))
    #expect(empty.failed == 1)
}
