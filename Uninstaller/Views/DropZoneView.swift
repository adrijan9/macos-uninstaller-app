import SwiftUI
import UniformTypeIdentifiers

struct DropZoneView: View {
    let permissions: PermissionsChecker.Status
    let choose: () -> Void
    let drop: (URL) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Drop an app here")
                    .font(.title2.weight(.semibold))
                Button("Choose App…", action: choose)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: 460, minHeight: 220)
            .background(hovering ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(hovering ? Color.accentColor : Color.secondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
            .onDrop(of: [.fileURL], isTargeted: $hovering) { providers in
                guard providers.count == 1, let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in drop(url) } }
                }
                return true
            }
            Spacer()
            PermissionStatusView(status: permissions)
        }
        .padding(28)
        .navigationTitle("Uninstall")
    }
}

struct PermissionStatusView: View {
    let status: PermissionsChecker.Status

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: status == .available ? "checkmark.shield" : "lock.shield")
                .foregroundStyle(status == .available ? .green : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                if status != .available {
                    Text("Give Uninstaller Full Disk Access to include protected Library folders.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if status != .available {
                Button("Open System Settings", action: PermissionsChecker.openFullDiskAccess)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }

    private var title: String {
        switch status {
        case .available: "Full Disk Access available"
        case .restricted: "Full Disk Access is restricted"
        case .unknown: "Full Disk Access could not be checked"
        }
    }
}
