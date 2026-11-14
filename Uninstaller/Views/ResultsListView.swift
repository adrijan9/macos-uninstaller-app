import AppKit
import ServiceManagement
import SwiftUI

struct ResultsListView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case safe = "Safe Only"
        case admin = "Needs Admin"

        var id: Self { self }
    }

    let app: TargetApp
    @ObservedObject var scan: ScanViewModel
    let mode: RemovalMode
    let review: () -> Void
    @State private var filter = Filter.all
    @State private var running = false
    @State private var quitting = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(app: app)
                if running {
                    HStack {
                        Label("Quit \(app.name) before uninstalling.", systemImage: "exclamationmark.circle")
                        Spacer()
                        Button(quitting ? "Quitting…" : "Quit App") {
                            Task {
                                quitting = true
                                await scan.quitApp()
                                quitting = false
                            }
                        }
                        .disabled(quitting)
                    }
                }
                if !scan.inaccessible.isEmpty {
                    DisclosureGroup {
                        Text(scan.inaccessible.joined(separator: "\n")).textSelection(.enabled)
                    } label: {
                        Label("\(scan.inaccessible.count) locations could not be scanned", systemImage: "lock")
                    }
                    .font(.callout)
                }
                HStack {
                    Picker("Filter", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .frame(maxWidth: 290)
                    Spacer()
                    Text("\(scan.items.count) found").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(20)

            Divider()

            if visibleItems.isEmpty {
                Text("No items match this filter.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(ItemGroup.group(visibleItems)) { group in
                        Section(group.category.rawValue) {
                            ForEach(group.items) { item in
                                SelectableItemRow(item: item, isSelected: scan.selection(for: item))
                            }
                        }
                    }
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if hasAdministrativeItems {
                    Text(mode == .permanent
                         ? "Administrator items require Move to Trash. Change the removal method in Settings."
                         : "The selected administrator items require authorization.")
                        .foregroundStyle(.secondary)
                    if mode == .trash && HelperClient.service.status != .enabled {
                        Text("Enable the administrator helper in Settings to remove these items.")
                            .foregroundStyle(.secondary)
                    }
                }
                if scan.selected.contains(where: { $0.safety == .risky }) {
                    Label("Your selection includes risky items.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Choose Another App", action: scan.reset)
                    Spacer()
                    Text("\(scan.selected.count) selected · \(ByteCount.summary(scan.selected.map(\.size)))")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Review Selection…", action: review)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.delete, modifiers: .command)
                        .disabled(scan.selected.isEmpty || running)
                }
            }
            .padding(16)
        }
        .navigationTitle("Scan Results")
        .task(id: app.url) {
            while !Task.isCancelled {
                running = AppPickerViewModel().running(app)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private var hasAdministrativeItems: Bool { scan.selected.contains(where: \.needsAdmin) }

    private var visibleItems: [FoundItem] {
        switch filter {
        case .all: scan.items
        case .safe: scan.items.filter { $0.safety == .safe }
        case .admin: scan.items.filter(\.needsAdmin)
        }
    }

}
