import Foundation
import PlayerCore
import SwiftUI

struct TrackDetailsView: View {
    let trackID: UUID
    @Environment(LibraryStore.self) private var library
    @State private var editing: MetadataField?

    private var track: Track? { library.tracks.first { $0.id == trackID } }

    var body: some View {
        Group {
            if let track {
                List {
                    Section("Track") {
                        ForEach([MetadataField.title, .artist, .album, .genre, .releaseYear], id: \.self) {
                            fieldRow($0, track: track)
                        }
                    }
                    Section {
                        ForEach(MetadataField.creditFields, id: \.self) { fieldRow($0, track: track) }
                    } header: {
                        Text("Credits & Release")
                    } footer: {
                        Text("Only supported embedded tags and your edits are shown. Unknown values are not inferred.")
                    }
                    Section {
                        if library.isRefreshingAlbumTags {
                            ProgressView("Reading local tags…")
                        } else {
                            Button("Refresh Missing Tags", systemImage: "arrow.clockwise") {
                                Task { await library.refreshAlbumTags(trackID: trackID) }
                            }
                        }
                        NavigationLink("Audio Information") { AudioInformationView(trackID: trackID) }
                    } footer: {
                        Text(
                            "Edits affect Fermata only. Refresh reads the owned audio without changing it or your edits."
                        )
                    }
                }
            } else {
                ContentUnavailableView("Song unavailable", systemImage: "music.note")
            }
        }
        .navigationTitle("Track Details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { editing in
            if let track {
                MetadataFieldEditor(track: track, field: editing) { value in
                    try update(editing, value: value)
                }
            }
        }
    }

    private func fieldRow(_ field: MetadataField, track: Track) -> some View {
        Button {
            editing = field
        } label: {
            LabeledContent {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: track.metadataValue(for: field) ?? "Unknown")
                        .foregroundStyle(.primary)
                    if track.metadataOverrides?[field] != nil {
                        Text("Edited").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } label: {
                Text(field.labelText)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit or reset this field")
    }

    private func update(_ field: MetadataField, value: String?) throws {
        guard let track else { throw CatalogError.notFound }
        var fields = Dictionary(
            uniqueKeysWithValues: MetadataField.allCases.compactMap { key in
                track.metadataOverrides?[key].map { (key, $0) }
            })
        fields[field] = value
        try library.setMetadataOverrides(MetadataValues(fields), for: trackID)
    }
}

private struct MetadataFieldEditor: View {
    let track: Track
    let field: MetadataField
    let onSave: (String?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    @State private var message: String?

    init(track: Track, field: MetadataField, onSave: @escaping (String?) throws -> Void) {
        self.track = track
        self.field = field
        self.onSave = onSave
        _value = State(initialValue: track.metadataValue(for: field) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(field.labelText, text: $value)
                        .autocorrectionDisabled()
                } footer: {
                    VStack(alignment: .leading) {
                        Text(
                            "Enter a value to override the imported metadata. Use Reset to Imported to remove your edit."
                        )
                        if field == .artist || field == .album {
                            Text(
                                "If two pinned groups merge, only the first pin remains. Reset does not recreate merged pins."
                            )
                        }
                    }
                }
                Section("Original library value") {
                    Text(verbatim: track.importedValue(for: field) ?? "Unknown")
                    if track.metadataOverrides?[field] != nil {
                        Button("Reset to Imported", role: .destructive) { save(nil) }
                    }
                }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle(field.labelText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(value) }
                        .disabled(field.normalized(value) == nil || value == track.metadataValue(for: field))
                }
            }
        }
    }

    private func save(_ value: String?) {
        do {
            try onSave(value)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
