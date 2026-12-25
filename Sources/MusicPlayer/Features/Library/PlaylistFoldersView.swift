import Foundation
import PlayerCore
import SwiftUI

struct PlaylistFolderRows: View {
    let parentID: UUID?
    let folders: [PlaylistFolder]
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let ids = folders.map(\.id)
        let move: (IndexSet, Int) -> Void = {
            library.reorderFolders(in: parentID, fromOffsets: $0, toOffset: $1, expected: ids)
        }
        ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
            HStack(spacing: 4) {
                NavigationLink {
                    PlaylistsView(folderID: folder.id)
                } label: {
                    Label(folder.name, systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                FolderActions(folder: folder, index: index, count: folders.count, move: move)
            }
            .moveActions(index: index, count: folders.count, move: move)
            Divider().accessibilityHidden(true)
        }
    }
}

private struct FolderActions: View {
    let folder: PlaylistFolder
    let index: Int
    let count: Int
    let move: (IndexSet, Int) -> Void
    @Environment(LibraryStore.self) private var library
    @State private var name = ""
    @State private var renaming = false
    @State private var moving = false
    @State private var deleting = false

    var body: some View {
        Menu {
            Button("Rename Folder…", systemImage: "pencil") {
                name = folder.name
                renaming = true
            }
            Button("Move to Folder…", systemImage: "folder") { moving = true }
            if index > 0 { Button("Move Up", systemImage: "arrow.up") { move(IndexSet(integer: index), index - 1) } }
            if index + 1 < count {
                Button("Move Down", systemImage: "arrow.down") { move(IndexSet(integer: index), index + 2) }
            }
            Button("Remove Folder…", systemImage: "trash", role: .destructive) { deleting = true }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Actions for folder \(folder.name)")
        .alert("Rename Folder", isPresented: $renaming) {
            TextField("Folder name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { library.renameFolder(folder.id, to: name) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(isPresented: $moving) {
            FolderMovePicker(currentParent: folder.parentID, movingFolder: folder.id) {
                library.moveFolder(folder.id, into: $0)
            }
        }
        .confirmationDialog("Remove “\(folder.name)”?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Remove Folder and Keep Contents", role: .destructive) { library.deleteFolder(folder.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Playlists and subfolders move up one level. No playlists or songs will be deleted.")
        }
    }
}

struct FolderMovePicker: View {
    let currentParent: UUID?
    var movingFolder: UUID? = nil
    let move: (UUID?) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let excluded = movingFolder.map { library.excludedFolderDestinations(for: $0) } ?? []
        let folders = library.folders.filter { !excluded.contains($0.id) }
        let parents = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.name) })
        NavigationStack {
            List {
                Section {
                    destination(nil, name: "Playlists (top level)", parent: nil)
                }
                Section("Folders") {
                    ForEach(folders) { folder in
                        destination(folder.id, name: folder.name, parent: folder.parentID.flatMap { parents[$0] })
                    }
                }
            }
            .navigationTitle("Move to Folder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func destination(_ id: UUID?, name: String, parent: String?) -> some View {
        Button {
            move(id)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: name)
                    if let parent { Text(verbatim: parent).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if id == currentParent { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(id == currentParent)
        .accessibilityValue(id == currentParent ? "Current location" : "")
    }
}
