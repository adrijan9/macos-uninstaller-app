import AppKit
import SwiftUI

struct SummaryView: View {
    let results: [RemovalResult]
    let historyError: String?
    let reset: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Uninstall Summary").font(.title2.weight(.semibold))
                Text("\(removed.count) removed · \(results.count - removed.count) failed")
                let trashed = removed.filter { $0.trashURL != nil }
                let deleted = removed.filter { $0.trashURL == nil }
                if !trashed.isEmpty {
                    Text("\(ByteCount.summary(trashed.map(\.size))) moved to Trash. Restore files from History.")
                }
                if !deleted.isEmpty {
                    Text("\(ByteCount.summary(deleted.map(\.size))) permanently deleted.")
                }
                if let historyError {
                    Label(historyError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            Divider()
            List(results) { result in
                VStack(alignment: .leading, spacing: 4) {
                    Label(result.item.url.lastPathComponent,
                          systemImage: result.error == nil ? "checkmark.circle" : "exclamationmark.circle")
                        .fontWeight(.medium)
                    Text(result.item.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if let error = result.error { Text(error).foregroundStyle(.red) }
                }
                .padding(.vertical, 4)
            }
            Divider()
            HStack {
                Button("Reveal Trash") {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                }
                Spacer()
                Button("Uninstall Another App", action: reset).buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .navigationTitle("Summary")
    }

    private var removed: [RemovedItem] { results.compactMap(\.removed) }
}
