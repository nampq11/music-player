// Headless Apple-framework smoke test. The temporary PCM fixture is silent; nothing plays.
import Foundation
import PlayerCore

@main
struct NativeImportCheck {
    enum Failure: Error { case mismatch(String) }

    private static func require(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure.mismatch(description) }
    }

    private static func silentWAV() -> Data {
        let frames = 4_410
        var bytes = Data()
        func tag(_ name: String) { bytes.append(contentsOf: name.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) {
            var number = value.littleEndian
            withUnsafeBytes(of: &number) { bytes.append(contentsOf: $0) }
        }
        tag("RIFF")
        little(UInt32(36 + frames * 2))
        tag("WAVE")
        tag("fmt ")
        little(UInt32(16))
        little(UInt16(1))
        little(UInt16(1))
        little(UInt32(44_100))
        little(UInt32(88_200))
        little(UInt16(2))
        little(UInt16(16))
        tag("data")
        little(UInt32(frames * 2))
        bytes.append(Data(repeating: 0, count: frames * 2))
        return bytes
    }

    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = try LibraryStorage(at: root.appendingPathComponent("Library", isDirectory: true))
        defer { try? manager.removeItem(at: root) }
        let bytes = silentWAV()
        let source = root.appendingPathComponent("Source.wav")
        try bytes.write(to: source)
        let track = try await AudioImport.prepare(source, storage: storage)
        guard let copy = storage.audioURL(for: track) else { throw Failure.mismatch("copy path") }
        try require(try Data(contentsOf: copy) == bytes, "copy must match original")
        try require(track.format == "WAV" && track.codec == "Linear PCM", "actual container and codec")
        try require(track.sampleRate == 44_100 && track.channels == 1 && track.bitDepth == 16, "PCM format")
        try require(abs(track.duration - 0.1) <= 1 / 44_100.0 && track.byteCount == bytes.count, "source length")
        try require(track.title == "Source" && track.contentHash?.count == 64, "title fallback and fingerprint")

        var catalog = try storage.load()
        try catalog.insert(track)
        try storage.save(catalog)
        let alias = root.appendingPathComponent("A different title.wav")
        try bytes.write(to: alias)
        let duplicate = try await AudioImport.prepare(alias, storage: storage)
        try require(duplicate.contentHash == track.contentHash, "content identity across names")
        do {
            try catalog.insert(duplicate)
            throw Failure.mismatch("duplicate accepted")
        } catch CatalogError.duplicateTrack {}
        try storage.discard(duplicate)

        let broken = root.appendingPathComponent("Broken.mp3")
        try Data("not a media file".utf8).write(to: broken)
        do {
            _ = try await AudioImport.prepare(broken, storage: storage)
            throw Failure.mismatch("unreadable input accepted")
        } catch let error as Failure { throw error } catch {}
        let files = try manager.contentsOfDirectory(at: storage.music, includingPropertiesForKeys: nil)
        try require(files.map(\.lastPathComponent) == [track.fileName], "no leaked failed/duplicate copies")
        try require(try storage.load().tracks == [track], "catalog reload")
        try catalog.remove(track.id)
        try storage.save(catalog)
        try storage.discard(track)
        try require(try Data(contentsOf: source) == bytes, "deletion must not touch source")
        print(
            "Passed native import, source properties, content identity, failure cleanup, persistence and removal. No playback."
        )
    }
}
