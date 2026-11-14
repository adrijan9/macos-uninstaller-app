import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppPickerViewModel {
    func choose() async -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.prompt = "Choose App"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }

    func running(_ app: TargetApp) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    func quit(_ app: TargetApp) async throws {
        let applications = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        applications.forEach { _ = $0.terminate() }
        let deadline = ContinuousClock.now + .seconds(6)
        while running(app) && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(200)) }
        if running(app) {
            throw UninstallerError.message("Quit \(app.name) from its menu or the Dock, then try again.")
        }
    }
}
