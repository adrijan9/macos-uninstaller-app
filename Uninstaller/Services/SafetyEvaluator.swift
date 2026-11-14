import Darwin
import Foundation

enum Paths {
    static func lexical(_ url: URL) -> URL {
        var components = [Substring]()
        for part in url.path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !components.isEmpty { components.removeLast() }
            default: components.append(part)
            }
        }
        return URL(fileURLWithPath: "/" + components.joined(separator: "/"))
    }

    static func canonical(_ url: URL) -> URL? {
        guard let pointer = realpath(url.path, nil) else { return nil }
        defer { free(pointer) }
        return URL(fileURLWithPath: String(cString: pointer))
    }

    static func isInside(_ child: URL, _ parent: URL) -> Bool {
        let parentPath = parent.path == "/" ? "/" : parent.path + "/"
        return child.path.hasPrefix(parentPath) && child.path != parent.path
    }

    static func fileInfo(_ url: URL) -> stat? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info : nil
    }

    static func isApple(_ name: String) -> Bool { name.lowercased().hasPrefix("com.apple.") }

    static func isOwn(_ name: String) -> Bool {
        let name = name.lowercased()
        let id = Product.bundleID.lowercased()
        return name == id || name.hasPrefix(id + ".") || name.hasPrefix(id + "-")
    }

    static func isProtected(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        let prefixes = ["/system", "/usr", "/bin", "/sbin", "/etc", "/private/etc", "/library/apple"]
        return prefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
            || url.pathComponents.contains { isApple($0) || isOwn($0) }
    }

    static func isProtectedUserFolder(_ url: URL, home: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let rootFolders = [".trash", "desktop", "documents", "downloads", "pictures", "movies",
                           "music", "public", "sites", "library", "applications", ".config", ".ssh", ".gnupg"]
        return url.path.caseInsensitiveCompare(home.path) == .orderedSame
            || (url.deletingLastPathComponent().path.caseInsensitiveCompare(home.path) == .orderedSame
                && rootFolders.contains(name))
            || url.path.lowercased().hasPrefix(home.appendingPathComponent(".Trash").path.lowercased() + "/")
    }

    static func hasRestrictedAncestor(_ url: URL) -> Bool {
        var current = url
        while current.path != "/" {
            if let info = fileInfo(current), info.st_flags & UInt32(SF_RESTRICTED) != 0 { return true }
            current.deleteLastPathComponent()
        }
        return false
    }
}

struct SafetyEvaluator: Sendable {
    let home: URL
    let ownBundle: URL?
    static let largeSize: Int64 = 1_073_741_824

    func blockReason(for input: URL, in location: ScanLocation) -> String? {
        guard input.isFileURL else { return "Only local files can be removed." }
        let url = Paths.lexical(input)
        let root = Paths.lexical(location.root)
        guard input.path == url.path, url.deletingLastPathComponent().path == root.path,
              location.exactItem.map({ $0.path == url.path }) ?? true else {
            return "This path is outside its scan location."
        }
        guard !location.informational else { return "This location is read-only." }
        guard Paths.canonical(root)?.path == root.path else {
            return "This scan location points somewhere else."
        }
        let info = Paths.fileInfo(url)
        let resolved: URL
        if let canonical = Paths.canonical(url) {
            resolved = canonical
        } else if info == nil || (info?.st_mode ?? 0) & S_IFMT != S_IFLNK {
            resolved = url
        } else {
            return "This symbolic link could not be resolved."
        }
        for path in [url, resolved] {
            if Paths.isProtected(path) || Paths.isProtectedUserFolder(path, home: home) {
                return "This path is protected."
            }
            if let own = ownBundle.flatMap(Paths.canonical),
               path.path.caseInsensitiveCompare(own.path) == .orderedSame || Paths.isInside(path, own)
                || Paths.isInside(own, path) {
                return "This path contains Uninstaller or its files."
            }
            if Paths.hasRestrictedAncestor(path) { return "System Integrity Protection restricts this path." }
        }
        guard Paths.isInside(resolved, root) else { return "This link points outside its scan location." }
        if location.category.isLaunchItem,
           let label = AppInspector.propertyList(at: url)?["Label"] as? String, LaunchItem.isProtected(label) {
            return "This launch service is protected."
        }
        return nil
    }

    func evaluate(_ item: inout FoundItem, app: TargetApp, shared: Bool, inUse: Bool, autoSelect: Bool) {
        item.notes = []
        if let target = item.symlinkTarget { item.notes.append("Symbolic link to \(target.path)") }
        if let reason = blockReason(for: item.url, in: item.location) {
            item.safety = .blocked
            item.notes.append(reason)
        } else if item.identity == nil {
            item.safety = .blocked
            item.notes.append("The file could not be inspected.")
        } else if item.needsAdmin || item.symlinkTarget != nil || shared || item.match.confidence < 0.6
                    || item.category == .launchDaemon || item.category == .helperTool {
            item.safety = .risky
            if shared { item.notes.append("Another installed application may use this item.") }
        } else if item.match.confidence < 0.9 || inUse || item.size == nil || (item.size ?? 0) >= Self.largeSize
                    || (item.category == .app && item.url.path != app.url.path) {
            item.safety = .review
        } else {
            item.safety = .safe
        }
        if item.needsAdmin && item.safety != .blocked { item.notes.append("Administrator approval required.") }
        if inUse { item.notes.append("A running process appears to be using this item.") }
        if (item.size ?? 0) >= Self.largeSize { item.notes.append("This item uses at least 1 GB.") }
        item.isSelected = autoSelect && item.safety == .safe
    }
}
