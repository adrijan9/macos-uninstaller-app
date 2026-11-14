import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ConfirmationSheet: View {
    let app: TargetApp
    @ObservedObject var scan: ScanViewModel
    let mode: RemovalMode
    let uninstall: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finalConfirmation = false
    @State private var exportError: String?

    private var items: [FoundItem] { scan.selected }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppHeader(app: app)
            if mode == .permanent {
                Label("The selected files will be permanently deleted.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            if items.contains(where: { $0.safety == .risky || $0.needsAdmin }) {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            List {
                ForEach(ItemGroup.group(scan.items)) { group in
                    Section(group.category.rawValue) {
                        ForEach(group.items) { item in
                            SelectableItemRow(item: item, isSelected: scan.selection(for: item))
                        }
                    }
                }
            }
            .frame(minHeight: 200)
            .border(.separator)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(items.count) selected · \(ByteCount.summary(items.map(\.size)))").fontWeight(.medium)
                    Text(mode.rawValue).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Export List…", action: export)
                    .disabled(items.isEmpty)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .trash ? "Move to Trash" : "Delete Permanently", role: mode == .permanent ? .destructive : nil) {
                    if mode == .permanent || items.contains(where: { $0.safety != .safe }) {
                        finalConfirmation = true
                    } else {
                        uninstall()
                    }
                }
                .disabled(items.isEmpty || (mode == .permanent && items.contains(where: \.needsAdmin)))
            }
        }
        .padding(22)
        .frame(minWidth: 620, idealWidth: 690, minHeight: 430, idealHeight: 500)
        .alert(mode == .trash ? "Uninstall \(app.name)?" : "Permanently delete these files?", isPresented: $finalConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button(mode.rawValue, role: .destructive, action: uninstall)
        } message: {
            Text(mode == .trash
                 ? "Your selection includes files that need review. Check their paths before continuing."
                 : "These files will not be recoverable from Trash.")
        }
        .alert("Export Failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    private var warning: String {
        if items.contains(where: \.needsAdmin) {
            if mode == .permanent { return "Administrator items require Move to Trash." }
            return "Administrator approval is required. Administrator files can be restored from History."
        }
        return "Risky items may affect other apps."
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(app.name) removal preview.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lines = items.map { item in
            "\(item.url.path)\t\(item.safety.rawValue)\t\(item.size.map(ByteCount.display) ?? "Unknown")\t\(item.match.reason)"
        }
        let content = (["\(app.name) (\(app.bundleID))", mode.rawValue, "Path\tSafety\tSize\tMatch"] + lines)
            .joined(separator: "\n") + "\n"
        do { try content.write(to: url, atomically: true, encoding: .utf8) }
        catch { exportError = error.localizedDescription }
    }
}
