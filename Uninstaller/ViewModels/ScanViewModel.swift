import SwiftUI

@MainActor
final class ScanViewModel: ObservableObject {
    enum Stage { case home, scanning, results }

    @Published private(set) var stage = Stage.home
    @Published private(set) var app: TargetApp?
    @Published private(set) var items = [FoundItem]()
    @Published private(set) var progress = ScanEvent.searching(completed: 0, total: 0, count: 0)
    @Published private(set) var inaccessible = [String]()
    @Published private(set) var permissions = PermissionsChecker.Status.unknown
    @Published var error: String?
    private var task: Task<Void, Never>?
    private let picker = AppPickerViewModel()

    var selected: [FoundItem] { items.filter(\.isSelected) }

    func refreshPermissions() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        Task {
            permissions = await Task.detached { PermissionsChecker.check(home: home) }.value
        }
    }

    func choose() async {
        if let url = await picker.choose() { scan(url) }
    }

    func scan(_ url: URL) {
        reset()
        stage = .scanning
        let settings = UserDefaults.standard
        let autoSelect = settings.object(forKey: "autoSelect") as? Bool ?? true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations = ScanLocations(home: Paths.canonical(home) ?? home,
                                      includeAdvanced: settings.bool(forKey: "advancedLocations"))
        let safety = SafetyEvaluator(home: locations.home, ownBundle: Bundle.main.bundleURL)
        let scanner = Scanner(locations: locations, safety: safety, autoSelect: autoSelect)
        task = Task {
            do {
                let target = try await Task.detached { try AppInspector.inspect(url) }.value
                try Task.checkCancellation()
                app = target
                for await event in scanner.events(for: target) {
                    guard !Task.isCancelled else { return }
                    progress = event
                    if case let .finished(items, inaccessible, _) = event {
                        self.items = items
                        self.inaccessible = inaccessible
                        stage = .results
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.error = error.localizedDescription
                    stage = .home
                }
            }
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        stage = .home
        app = nil
        items = []
        progress = .searching(completed: 0, total: 0, count: 0)
        inaccessible = []
        error = nil
    }

    func selection(for item: FoundItem) -> Binding<Bool> {
        Binding(
            get: { self.items.first { $0.id == item.id }?.isSelected ?? false },
            set: { selected in
                guard let index = self.items.firstIndex(where: { $0.id == item.id }),
                      self.items[index].safety != .blocked else { return }
                self.items[index].isSelected = selected
            }
        )
    }

    func quitApp() async {
        guard let app else { return }
        do { try await picker.quit(app) }
        catch { self.error = error.localizedDescription }
    }
}
