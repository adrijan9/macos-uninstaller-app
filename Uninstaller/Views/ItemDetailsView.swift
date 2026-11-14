import AppKit
import SwiftUI

struct AppHeader: View {
    let app: TargetApp

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 52, height: 52)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title2.weight(.semibold))
                if let version = app.version {
                    Text("Version \(version)").foregroundStyle(.secondary)
                }
                Text(app.bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct ItemDetailsView: View {
    let item: FoundItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.url.lastPathComponent).fontWeight(.medium)
                Spacer()
                Label(item.safety.rawValue, systemImage: icon)
                    .foregroundStyle(color)
                    .font(.caption.weight(.semibold))
                Text(item.size.map(ByteCount.display) ?? "Size unavailable")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: 88, alignment: .trailing)
            }
            Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text(item.match.reason).font(.caption).foregroundStyle(.secondary)
            ForEach(item.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var icon: String {
        switch item.safety {
        case .safe: "checkmark.shield"
        case .review: "exclamationmark.circle"
        case .risky: "exclamationmark.triangle"
        case .blocked: "lock.shield"
        }
    }

    private var color: Color {
        switch item.safety {
        case .safe: .green
        case .review: Color(nsColor: .systemBrown)
        case .risky: .orange
        case .blocked: .red
        }
    }
}

struct SelectableItemRow: View {
    let item: FoundItem
    @Binding var isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Select \(item.url.lastPathComponent)", isOn: $isSelected)
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(item.safety == .blocked)
            ItemDetailsView(item: item)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal \(item.url.lastPathComponent) in Finder")
        }
        .padding(.vertical, 4)
    }
}

struct ItemGroup: Identifiable {
    let category: ItemCategory
    let items: [FoundItem]

    var id: ItemCategory { category }

    static func group(_ items: [FoundItem]) -> [Self] {
        let grouped = Dictionary(grouping: items, by: \.category)
        return ItemCategory.allCases.compactMap { category in
            grouped[category].map { Self(category: category, items: $0) }
        }
    }
}

enum ByteCount {
    static func display(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func summary(_ sizes: [Int64?]) -> String {
        let measured = sizes.compactMap { $0 }
        if measured.isEmpty, !sizes.isEmpty { return "Size unavailable" }
        let total = display(measured.reduce(0, +))
        if measured.count < sizes.count { return "At least \(total)" }
        return total
    }
}
