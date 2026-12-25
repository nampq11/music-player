import SwiftUI

struct ImportStatus: View {
    let open: () -> Void
    var compact = false
    @Environment(LibraryStore.self) private var library

    var body: some View {
        if let report = library.importReport {
            Button(action: open) {
                HStack(spacing: 6) {
                    if library.isImporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "tray")
                    }
                    if !compact {
                        Text(status(report))
                            .font(.subheadline)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(status(report))
            .accessibilityHint("Open import progress and results")
        }
    }

    private func status(_ report: ImportReport) -> String {
        if !library.isImporting { return "Import results" }
        if library.isCancellingImport { return "Stopping import…" }
        if let total = report.total { return "Importing: \(report.processed) / \(total)" }
        return "Finding audio files…"
    }
}
