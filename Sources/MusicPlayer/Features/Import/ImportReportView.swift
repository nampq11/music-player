import Foundation
import SwiftUI

struct ImportReportView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let report = library.importReport {
                    Section {
                        if library.isImporting {
                            if let total = report.total, total > 0 {
                                ProgressView(value: Double(report.processed), total: Double(total)) {
                                    Text("\(report.processed) of \(total) processed")
                                }
                            } else {
                                ProgressView("Finding audio files…")
                            }
                            Button(library.isCancellingImport ? "Stopping…" : "Cancel import", role: .destructive) {
                                library.cancelImport()
                            }
                            .disabled(library.isCancellingImport)
                        } else {
                            Text(report.incompleteScan || report.cancelled > 0 ? "Import stopped." : "Import finished.")
                                .font(.headline)
                            if report.incompleteScan {
                                Text("The scan was interrupted. Unseen files are not counted.")
                            }
                        }
                        if report.limitReached {
                            Text("The folder scan reached its entry limit. Select smaller folders to import the rest.")
                        }
                    }
                    Section("Results") {
                        LabeledContent("Imported", value: report.imported.formatted())
                        LabeledContent("Duplicates", value: report.duplicates.formatted())
                        LabeledContent("Unsupported", value: report.unsupported.formatted())
                        LabeledContent("Failed", value: report.failed.formatted())
                        LabeledContent("Cancelled", value: report.cancelled.formatted())
                    }
                    if report.failed > 0 {
                        Section("Files and storage") {
                            Text(
                                "Some items could not be read or saved. Check Files access and available storage. Unreadable folder contents are not counted."
                            )
                            if let failure = report.firstFailure {
                                Text(failure).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Import music")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(library.isImporting ? "Close" : "Done") {
                        library.dismissImportReport()
                        dismiss()
                    }
                }
            }
        }
    }
}
