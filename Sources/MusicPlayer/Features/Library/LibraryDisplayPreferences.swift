import PlayerCore
import SwiftUI

enum LibrarySection: String, CaseIterable, Sendable {
    case songs = "Songs"
    case albums = "Albums"
    case artists = "Artists"
}

/// Presentation preferences are device-local and do not change library records or playback.
struct LibraryDisplayOptions: Equatable, Sendable {
    var showsArtwork = true
    var showsPins = true
    var showsDuration = false
    var compactRows = false
    var defaultSection: LibrarySection = .songs

    func usesCompactRows(at size: DynamicTypeSize) -> Bool {
        compactRows && !size.isAccessibilitySize
    }
}

struct LibraryDisplayPreferences: DynamicProperty {
    @AppStorage("library.showArtwork") var showsArtwork = true
    @AppStorage("library.showPins") var showsPins = true
    @AppStorage("library.showDuration") var showsDuration = false
    @AppStorage("library.compactRows") var compactRows = false
    @AppStorage("library.defaultSection") var defaultSection = LibrarySection.songs

    var options: LibraryDisplayOptions {
        LibraryDisplayOptions(
            showsArtwork: showsArtwork, showsPins: showsPins, showsDuration: showsDuration, compactRows: compactRows,
            defaultSection: defaultSection)
    }
}

extension EnvironmentValues {
    @Entry var libraryDisplay = LibraryDisplayOptions()
}

struct LibraryDisplaySettingsView: View {
    @Environment(LibraryStore.self) private var library
    private var preferences = LibraryDisplayPreferences()

    var body: some View {
        Form {
            Section("Display") {
                Toggle("Library artwork", isOn: preferences.$showsArtwork)
                Toggle("Track duration", isOn: preferences.$showsDuration)
                Toggle("Compact rows", isOn: preferences.$compactRows)
                Toggle("Show Pins", isOn: preferences.$showsPins)
            }
            Section {
                Picker("Default view", selection: preferences.$defaultSection) {
                    ForEach(LibrarySection.allCases, id: \.self) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
            } footer: {
                Text("Applies when opening the Library in a new app session.")
            }
            Section("Sort songs") {
                Picker("Order", selection: Binding(get: { library.songOrder }, set: library.setSongOrder)) {
                    ForEach(SongOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
            }
        }
        .navigationTitle("Library Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
