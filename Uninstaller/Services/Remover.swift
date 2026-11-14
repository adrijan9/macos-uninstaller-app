import AppKit
import Darwin
import Foundation

struct RemovalResult: Identifiable {
    var id: String { item.id }
    let item: FoundItem
    let removed: RemovedItem?
    let error: String?
}

typealias PrivilegedOperation = (PrivilegedRequest) async throws -> URL?

struct Remover {
    let locations: ScanLocations
    let safety: SafetyEvaluator
    var privileged: PrivilegedOperation?

    func remove(_ item: FoundItem, app: TargetApp, mode: RemovalMode) async throws -> RemovedItem {
        guard item.isSelected, item.safety != .blocked else {
            throw UninstallerError.message("This item is blocked or was not selected.")
        }
        try await verifyStopped(app)
        try verify(item, app: app)
        if item.needsAdmin {
            guard mode == .trash, let privileged else {
                throw UninstallerError.message("Administrator items require the helper and Move to Trash.")
            }
            let trashURL = try await privileged(.move(item, app: app))
            guard let trashURL else { throw UninstallerError.message("The helper did not return a Trash location.") }
            return RemovedItem(item: item, trashURL: trashURL)
        }

        try await LaunchItem.unload(item.url, category: item.category, app: app, uid: getuid(), domain: .user)
        try verify(item, app: app)

        switch mode {
        case .trash:
            var result: NSURL?
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &result)
            return RemovedItem(item: item, trashURL: result as URL?)
        case .permanent:
            try FileManager.default.removeItem(at: item.url)
            return RemovedItem(item: item, trashURL: nil)
        }
    }

    func restore(_ item: RemovedItem, app: TargetApp) async throws {
        guard item.restoredAt == nil, let trashURL = item.trashURL, let identity = item.trashIdentity else {
            throw UninstallerError.message("There is no Trash copy to restore.")
        }
        guard let location = location(for: item.originalURL, category: item.category, app: app, restore: true),
              location.needsAdmin == item.needsAdmin else {
            throw UninstallerError.message("The original location is outside the allowed folders.")
        }
        if let reason = safety.blockReason(for: item.originalURL, in: location) {
            throw UninstallerError.message(reason)
        }
        guard Paths.fileInfo(item.originalURL) == nil else {
            throw UninstallerError.message("A file already exists at the original location.")
        }
        if item.needsAdmin {
            guard let privileged else { throw UninstallerError.message("Enable the administrator helper first.") }
            _ = try await privileged(.restore(item, app: app, source: trashURL, identity: identity))
        } else {
            guard TrashPath.isValid(trashURL, home: locations.home, uid: getuid()),
                  Paths.fileInfo(trashURL).map(FileIdentity.init) == identity else {
                throw UninstallerError.message("The original item is no longer in Trash.")
            }
            if let stat = Paths.fileInfo(trashURL), stat.st_mode & S_IFMT == S_IFLNK {
                guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: trashURL.path),
                      let target = Paths.canonical(URL(fileURLWithPath: destination,
                          relativeTo: URL(fileURLWithPath: location.root.path, isDirectory: true))),
                      Paths.isInside(target, location.root), !Paths.isProtected(target),
                      !Paths.hasRestrictedAncestor(target) else {
                    throw UninstallerError.message("The link target is outside its allowed location.")
                }
            }
            if item.category == .app {
                guard AppInspector.infoPlist(at: trashURL)?["CFBundleIdentifier"] as? String == app.bundleID else {
                    throw UninstallerError.message("The bundle in Trash no longer matches the selected app.")
                }
            }
            let parent = item.originalURL.deletingLastPathComponent()
            guard Paths.fileInfo(parent).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true else {
                throw UninstallerError.message("The original folder is missing.")
            }
            if renamex_np(trashURL.path, item.originalURL.path, UInt32(RENAME_EXCL)) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    private func verifyStopped(_ app: TargetApp) async throws {
        let running = await MainActor.run {
            !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        }
        guard !running else { throw UninstallerError.message("Quit \(app.name) before removing its files.") }
    }

    private func verify(_ item: FoundItem, app: TargetApp) throws {
        guard let location = location(for: item.url, category: item.category, app: app, restore: false),
              location.needsAdmin == item.needsAdmin else {
            throw UninstallerError.message("This item is outside the allowed folders.")
        }
        if let reason = safety.blockReason(for: item.url, in: location) {
            throw UninstallerError.message(reason)
        }
        guard let stat = Paths.fileInfo(item.url), FileIdentity(stat) == item.identity else {
            throw UninstallerError.message("The file was moved, replaced, or removed after the scan.")
        }
        let launchInfo = item.category.isLaunchItem ? AppInspector.propertyList(at: item.url) : nil
        guard let match = Matcher.match(item.url, location: location, app: app, launchInfo: launchInfo),
              match.confidence >= item.match.confidence else {
            throw UninstallerError.message("The file no longer matches the selected application.")
        }
    }

    private func location(for url: URL, category: ItemCategory, app: TargetApp, restore: Bool) -> ScanLocation? {
        if category == .app {
            guard url.pathExtension.lowercased() == "app" else { return nil }
            // An application selected in the picker or discovered by bundle identifier can live anywhere.
            return ScanLocation(root: url.deletingLastPathComponent(), category: .app, exactItem: url)
        }
        var allowed = locations.userLocations + locations.systemLocations + locations.additionalLocations(for: app)
        if restore && !locations.includeAdvanced {
            var advanced = locations
            advanced.includeAdvanced = true
            allowed += advanced.additionalLocations(for: app)
        }
        return allowed.first {
            $0.category == category && $0.root.path == url.deletingLastPathComponent().path
                && ($0.exactItem.map { $0.path == url.path } ?? true)
        }
    }
}

enum TrashPath {
    static func isValid(_ url: URL, home: URL, uid: uid_t) -> Bool {
        guard url.isFileURL, Paths.lexical(url).path == url.path else { return false }
        let parent = url.deletingLastPathComponent()
        guard Paths.canonical(parent)?.path == parent.path else { return false }
        if parent.path == home.appendingPathComponent(".Trash").path { return true }
        if parent.path == "/.Trashes/\(uid)" { return true }
        let parts = parent.pathComponents
        return parts.count == 5 && parts[1] == "Volumes" && parts[3] == ".Trashes" && parts[4] == String(uid)
    }
}
