import AppKit
import SwiftUI

@MainActor
final class UninstallViewModel: ObservableObject {
    enum Stage { case idle, removing, summary }

    @Published private(set) var stage = Stage.idle
    @Published private(set) var results = [RemovalResult]()
    @Published private(set) var history = [HistoryEntry]()
    @Published private(set) var total = 0
    @Published private(set) var current: FoundItem?
    @Published private(set) var restoring = false
    @Published private(set) var historyError: String?
    @Published var error: String?

    private let store = HistoryStore()
    var historyURL: URL { store.url }

    func refreshHistory() async {
        do {
            history = try await store.entries()
            historyError = nil
        } catch {
            historyError = error.localizedDescription
        }
    }

    func start(items: [FoundItem], app: TargetApp, mode: RemovalMode) async {
        guard stage == .idle, !restoring, !items.isEmpty else { return }
        guard !AppPickerViewModel().running(app) else {
            error = "Quit \(app.name) before uninstalling."
            return
        }
        stage = .removing
        results = []
        // Move launch items first and the application last, so the helper can still verify its bundle.
        let ordered = items.filter { $0.category.isLaunchItem }
            + items.filter { !$0.category.isLaunchItem && $0.category != .app }
            + items.filter { $0.category == .app }
        total = ordered.count
        let entry = HistoryEntry(id: UUID(), date: Date(), app: app, mode: mode, items: [])
        let needsAdmin = mode == .trash && ordered.contains(where: \.needsAdmin)
        let admin = await Self.authorizeIfNeeded(needsAdmin)
        if case let .failure(error) = admin {
            self.error = error.localizedDescription
            stage = .idle
            return
        }
        let remover = makeRemover(authorization: try? admin.get())
        var logError: String?
        for item in ordered {
            current = item
            do {
                let removed = try await remover.remove(item, app: app, mode: mode)
                do { try await store.append(removed, to: entry) }
                catch { logError = "Some removals could not be recorded: \(error.localizedDescription)" }
                results.append(RemovalResult(item: item, removed: removed, error: nil))
            } catch {
                results.append(RemovalResult(item: item, removed: nil, error: error.localizedDescription))
            }
        }
        await refreshHistory()
        if let logError { historyError = logError }
        current = nil
        stage = .summary
    }

    func restore(_ item: RemovedItem, from entry: HistoryEntry) async {
        guard !restoring, stage != .removing else { return }
        restoring = true
        defer { restoring = false }
        do {
            let authorization = try await Self.authorizeIfNeeded(item.needsAdmin).get()
            try await makeRemover(authorization: authorization).restore(item, app: entry.app)
            try await store.markRestored(item.id, from: entry.id)
            await refreshHistory()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func reset() {
        guard stage != .removing else { return }
        stage = .idle
        results = []
        total = 0
    }

    private static func authorizeIfNeeded(_ needed: Bool) async -> Result<Data?, Error> {
        guard needed else { return .success(nil) }
        return await Task.detached { Result { try HelperClient.authorize() } }.value
    }

    private func makeRemover(authorization: Data?) -> Remover {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations = ScanLocations(home: Paths.canonical(home) ?? home,
                                      includeAdvanced: UserDefaults.standard.bool(forKey: "advancedLocations"))
        let safety = SafetyEvaluator(home: locations.home, ownBundle: Bundle.main.bundleURL)
        if let authorization {
            return Remover(locations: locations, safety: safety) { request in
                try await HelperClient.perform(request, authorization: authorization)
            }
        }
        return Remover(locations: locations, safety: safety)
    }
}
