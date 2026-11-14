import Darwin
import Foundation

struct ScanLocation: Equatable, Sendable {
    let root: URL
    let category: ItemCategory
    var needsAdmin = false
    var informational = false
    var exactItem: URL?
}

struct ScanLocations: Sendable {
    let home: URL
    var systemLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)
    var systemApplications = URL(fileURLWithPath: "/Applications", isDirectory: true)
    var includeAdvanced = false

    var applicationRoots: [URL] {
        [systemApplications, home.appendingPathComponent("Applications", isDirectory: true)]
    }

    var userLocations: [ScanLocation] {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let folders: [(String, ItemCategory)] = [
            ("Application Support", .appSupport), ("Caches", .caches),
            ("Preferences", .preferences), ("Preferences/ByHost", .preferences),
            ("Containers", .containers), ("Group Containers", .groupContainers),
            ("Saved Application State", .savedState), ("Logs", .logs),
            ("Logs/DiagnosticReports", .logs), ("LaunchAgents", .launchAgent),
            ("Cookies", .cookies), ("WebKit", .webData), ("HTTPStorages", .webData),
            ("Application Scripts", .scripts)
        ]
        return folders.map { ScanLocation(root: library.appendingPathComponent($0.0, isDirectory: true), category: $0.1) }
    }

    var systemLocations: [ScanLocation] {
        let folders: [(String, ItemCategory)] = [
            ("Application Support", .appSupport), ("Preferences", .preferences), ("Caches", .caches),
            ("LaunchAgents", .launchAgent), ("LaunchDaemons", .launchDaemon),
            ("PrivilegedHelperTools", .helperTool), ("Extensions", .extensionFiles), ("Receipts", .receipts)
        ]
        return folders.map {
            ScanLocation(root: systemLibrary.appendingPathComponent($0.0, isDirectory: true),
                         category: $0.1, needsAdmin: true, informational: $0.1 == .receipts || $0.1 == .extensionFiles)
        }
    }

    func additionalLocations(for app: TargetApp) -> [ScanLocation] {
        let config = home.appendingPathComponent(".config", isDirectory: true)
        var locations = [ScanLocation(root: config, category: .other)]
        for name in Set([app.name, app.url.deletingPathExtension().lastPathComponent]) where
            !name.isEmpty && !name.contains("/") && name != "." && name != ".." {
            locations.append(ScanLocation(root: home, category: .other,
                                          exactItem: home.appendingPathComponent("." + name)))
        }
        if includeAdvanced {
            // These Darwin directories are the current user's C and T folders under /private/var/folders.
            for key in [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR] {
                let length = confstr(key, nil, 0)
                guard length > 1 else { continue }
                var buffer = [CChar](repeating: 0, count: length)
                guard confstr(key, &buffer, length) == length else { continue }
                let url = URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
                guard let root = Paths.canonical(url),
                      Paths.isInside(root, URL(fileURLWithPath: "/private/var/folders")),
                      ["C", "T"].contains(root.lastPathComponent) else { continue }
                locations.append(ScanLocation(root: root, category: .caches,
                                              exactItem: root.appendingPathComponent(app.bundleID)))
            }
        }
        return locations
    }
}
