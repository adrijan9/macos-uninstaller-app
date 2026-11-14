import SwiftUI

@main
struct UninstallerApp: App {
    @StateObject private var scan = ScanViewModel()
    @StateObject private var uninstall = UninstallViewModel()
    @State private var chooseApp = false

    var body: some Scene {
        Window("Uninstaller", id: "main") {
            MainView(scan: scan, uninstall: uninstall, chooseApp: $chooseApp)
                .frame(minWidth: 660, minHeight: 510)
        }
        .defaultSize(width: 880, height: 650)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose App…") { chooseApp = true }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(uninstall.stage == .removing || uninstall.restoring
                              || scan.stage == .scanning || chooseApp)
            }
        }

        Settings {
            SettingsView(historyURL: uninstall.historyURL)
        }
    }
}
