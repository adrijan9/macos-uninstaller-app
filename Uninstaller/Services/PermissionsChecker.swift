import AppKit

enum PermissionsChecker {
    enum Status { case available, restricted, unknown }

    static func check(home: URL) -> Status {
        let safari = home.appendingPathComponent("Library/Safari", isDirectory: true)
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: safari.path)
            return .available
        } catch let error as NSError {
            if error.code == NSFileReadNoPermissionError { return .restricted }
            return .unknown
        }
    }

    @MainActor static func openFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
