import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Incoming files use the coordinated, bounded reader; FileDocument is only used to export.
struct ExportedJSONDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
