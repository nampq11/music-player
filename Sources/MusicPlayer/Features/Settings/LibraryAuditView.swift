import PlayerCore
import SwiftUI

struct LibraryAuditView: View {
    @Environment(LibraryStore.self) private var library
    @State private var verifyContent = false
    @State private var report: LibraryAuditReport?
    @State private var work: Task<Void, Never>?
    @State private var checked = 0
    @State private var total = 0
    @State private var message: String?

    private var libraryBusy: Bool { library.isImporting || library.isRemovingTracks }

    var body: some View {
        List {
            Section {
                Toggle("Verify Audio Digests", isOn: $verifyContent)
                    .disabled(work != nil)
                if work != nil {
                    if total > 0, checked < total {
                        ProgressView(value: Double(checked), total: Double(total)) {
                            Text("Checking \(checked) of \(total) songs")
                        }
                    } else {
                        ProgressView("Checking catalog and local files…")
                    }
                    Button("Cancel Check", role: .cancel) { work?.cancel() }
                } else {
                    Button("Check Library", systemImage: "checkmark.shield", action: start)
                        .disabled(libraryBusy)
                }
                if libraryBusy {
                    Text("Finish importing or removing songs before checking.").foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "The default check compares catalog records and file sizes, not audio contents. Digest verification reads every eligible owned audio file and may take longer. Neither option changes anything."
                )
            }
            if let report {
                reportSections(report)
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .navigationTitle("Library Check")
        .onDisappear { work?.cancel() }
        .onChange(of: library.tracks) { _, _ in invalidate() }
        .onChange(of: libraryBusy) { _, busy in if busy { invalidate() } }
    }

    @ViewBuilder
    private func reportSections(_ report: LibraryAuditReport) -> some View {
        let counts = report.songs.reduce(into: [LibraryAuditStatus: Int]()) { $0[$1.status, default: 0] += 1 }
        Section("Summary") {
            LabeledContent("Check type", value: report.verifiedContent ? "Digest verification" : "File size")
            LabeledContent("Songs checked", value: report.songs.count.formatted())
            ForEach(LibraryAuditStatus.allCases, id: \.self) { status in
                if let count = counts[status] { LabeledContent(status.rawValue, value: count.formatted()) }
            }
            LabeledContent("Unindexed UUID files", value: report.unindexed.count.formatted())
        }
        let actions = report.songs.filter { !$0.status.isHealthy }
        if !actions.isEmpty {
            Section {
                ForEach(actions) { song in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: song.title)
                        Text(verbatim: song.artist).font(.subheadline).foregroundStyle(.secondary)
                        Text(song.status.rawValue).font(.caption.weight(.semibold))
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Review (\(actions.count.formatted()))")
            } footer: {
                Text(
                    "Missing or changed songs may require the original audio. Use Library Backup and the existing import or confirmed removal actions. A missing saved digest is not evidence of corruption."
                )
            }
        }
        if !report.unindexed.isEmpty {
            Section {
                ForEach(report.unindexed) { file in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.kind.rawValue + (file.isRegular ? "" : " · Unreadable or unsafe"))
                        Text(verbatim: file.name).font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Unindexed Files")
            } footer: {
                Text("These recognized names have no catalog reference. Fermata has not opened or removed them.")
            }
        }
    }

    private func start() {
        guard work == nil, !libraryBusy else { return }
        report = nil
        message = nil
        checked = 0
        total = library.tracks.count
        work = Task {
            defer { work = nil }
            do {
                let result = try await library.auditLibrary(verifyContent: verifyContent) { done, count in
                    checked = done
                    total = count
                }
                try Task.checkCancellation()
                report = result
            } catch is CancellationError {
                if message == nil { message = "Check cancelled. No changes were made." }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func invalidate() {
        if work != nil || report != nil {
            work?.cancel()
            report = nil
            message = CatalogError.staleAudit.localizedDescription
        }
    }
}
