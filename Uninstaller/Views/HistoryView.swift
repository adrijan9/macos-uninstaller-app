import SwiftUI

struct HistoryView: View {
    @ObservedObject var uninstall: UninstallViewModel
    @State private var pending: (item: RemovedItem, entry: HistoryEntry)?

    var body: some View {
        Group {
            if let error = uninstall.historyError, uninstall.history.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle").padding()
            } else if uninstall.history.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 30)).accessibilityHidden(true)
                    Text("No uninstall history").font(.title3)
                }
                .foregroundStyle(.secondary)
            } else {
                List {
                    ForEach(uninstall.history) { entry in
                        Section {
                            ForEach(entry.items) { item in row(item, entry: entry) }
                        } header: {
                            Text("\(entry.app.name) · \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                        }
                    }
                }
            }
        }
        .navigationTitle("History")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await uninstall.refreshHistory() }
        .alert("Restore from Trash?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { selection in
            Button("Cancel", role: .cancel) {}
            Button("Restore") {
                Task { await uninstall.restore(selection.item, from: selection.entry) }
            }
        } message: { selection in
            Text(selection.item.originalURL.path)
        }
    }

    private func row(_ item: RemovedItem, entry: HistoryEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.originalURL.lastPathComponent).fontWeight(.medium)
                Text(item.originalURL.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            if item.restoredAt != nil {
                Text("Restored").foregroundStyle(.secondary)
            } else if item.trashURL != nil {
                Button("Restore…") { pending = (item, entry) }.disabled(uninstall.restoring)
            } else {
                Text("Permanently deleted").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}
