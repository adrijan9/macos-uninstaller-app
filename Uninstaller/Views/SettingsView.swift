import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let historyURL: URL
    @AppStorage("permanentDeletion") private var permanentlyDelete = false
    @AppStorage("advancedLocations") private var advancedLocations = false
    @AppStorage("autoSelect") private var autoSelect = true
    @Environment(\.appearsActive) private var active
    @State private var helperStatus = HelperClient.service.status
    @State private var error: String?

    var body: some View {
        Form {
            Section("Scanning") {
                Toggle("Automatically select safe items", isOn: $autoSelect)
                Toggle("Include advanced cache and temporary folders", isOn: $advancedLocations)
            }

            Section("Removal") {
                Picker("Default removal method", selection: $permanentlyDelete) {
                    Text("Move to Trash").tag(false)
                    Text("Delete Permanently").tag(true)
                }
                Text("Permanent deletion always requires a second confirmation.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Administrator Helper") {
                LabeledContent("Status", value: helperLabel)
                if !HelperClient.hasTeamSignature {
                    Text("Install a Developer ID-signed build to enable the administrator helper.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if helperStatus != .enabled {
                    Button(helperStatus == .requiresApproval ? "Open Login Items" : "Enable Helper…") {
                        do { try HelperClient.enable() }
                        catch { self.error = error.localizedDescription }
                        helperStatus = HelperClient.service.status
                    }
                } else {
                    Button("Disable Helper…") {
                        do { try HelperClient.service.unregister() }
                        catch { self.error = error.localizedDescription }
                        helperStatus = HelperClient.service.status
                    }
                }
            }

            Section("Removal History") {
                Text(historyURL.path).font(.caption).textSelection(.enabled)
                Button("Reveal History in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([historyURL])
                }
                .disabled(!FileManager.default.fileExists(atPath: historyURL.path))
            }
        }
        .formStyle(.grouped)
        .frame(width: 510)
        .padding(8)
        .onChange(of: active) { if $0 { helperStatus = HelperClient.service.status } }
        .alert("Administrator Helper", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var helperLabel: String {
        guard HelperClient.hasTeamSignature else { return "Signing required" }
        switch helperStatus {
        case .enabled: return "Enabled"
        case .requiresApproval: return "Needs approval in System Settings"
        case .notFound: return "Unavailable"
        default: return "Disabled"
        }
    }
}
