import SwiftUI

struct MainView: View {
    enum Page: String, CaseIterable, Identifiable {
        case uninstall = "Uninstall"
        case history = "History"

        var id: Self { self }
        var icon: String { self == .uninstall ? "shippingbox" : "clock.arrow.circlepath" }
    }

    @ObservedObject var scan: ScanViewModel
    @ObservedObject var uninstall: UninstallViewModel
    @Binding var chooseApp: Bool
    @State private var page: Page? = .uninstall
    @State private var confirm = false
    @State private var confirmationMode = RemovalMode.trash
    @Environment(\.appearsActive) private var active
    @AppStorage("permanentDeletion") private var permanentlyDelete = false

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { page in
                Label(page.rawValue, systemImage: page.icon).tag(page)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 140, ideal: 160)
            .disabled(uninstall.stage == .removing)
        } detail: {
            Group {
                if page == .history {
                    HistoryView(uninstall: uninstall)
                } else {
                    detail
                }
            }
        }
        .onChange(of: chooseApp) { requested in
            if requested {
                Task {
                    page = .uninstall
                    uninstall.reset()
                    await scan.choose()
                    chooseApp = false
                }
            }
        }
        .onChange(of: active) { if $0 { scan.refreshPermissions() } }
        .task {
            scan.refreshPermissions()
            await uninstall.refreshHistory()
        }
        .sheet(isPresented: $confirm) {
            if let app = scan.app {
                ConfirmationSheet(app: app, scan: scan, mode: confirmationMode) {
                    let items = scan.selected
                    let mode = confirmationMode
                    confirm = false
                    Task { await uninstall.start(items: items, app: app, mode: mode) }
                }
            }
        }
        .alert("Uninstaller", isPresented: Binding(
            get: { scan.error != nil || uninstall.error != nil },
            set: { if !$0 { scan.error = nil; uninstall.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(scan.error ?? uninstall.error ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch uninstall.stage {
        case .removing:
            ScanProgressView(title: "Uninstalling", detail: uninstall.current?.url.lastPathComponent ?? "Preparing…",
                             completed: uninstall.results.count, total: uninstall.total, cancel: nil)
        case .summary:
            SummaryView(results: uninstall.results, historyError: uninstall.historyError) {
                uninstall.reset()
                scan.reset()
            }
        case .idle:
            switch scan.stage {
            case .home:
                DropZoneView(permissions: scan.permissions, choose: { chooseApp = true }, drop: scan.scan)
            case .scanning:
                switch scan.progress {
                case let .searching(completed, total, count):
                    ScanProgressView(title: "Scanning for files", detail: "\(count) items found",
                                     completed: completed, total: total, cancel: scan.reset)
                case let .measuring(completed, total):
                    ScanProgressView(title: "Checking file sizes and safety", detail: "\(total) items found",
                                     completed: completed, total: total, cancel: scan.reset)
                case .finished: ProgressView()
                }
            case .results:
                if let app = scan.app {
                    ResultsListView(app: app, scan: scan, mode: permanentlyDelete ? .permanent : .trash) {
                        confirmationMode = permanentlyDelete ? .permanent : .trash
                        confirm = true
                    }
                }
            }
        }
    }
}
