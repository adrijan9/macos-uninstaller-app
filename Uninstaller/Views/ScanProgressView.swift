import SwiftUI

struct ScanProgressView: View {
    let title: String
    let detail: String
    let completed: Int
    let total: Int
    let cancel: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.title2.weight(.semibold))
            if total > 0 {
                ProgressView(value: Double(completed), total: Double(total))
                    .accessibilityLabel(title)
            } else {
                ProgressView()
                    .accessibilityLabel(title)
            }
            Text(detail).foregroundStyle(.secondary)
            if let cancel {
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Cancel", action: cancel)
                    .keyboardShortcut(".", modifiers: .command)
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: 330)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
