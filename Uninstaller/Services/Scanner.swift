import AppKit
import Darwin
import Foundation

enum ScanEvent: Sendable {
    case searching(completed: Int, total: Int, count: Int)
    case measuring(completed: Int, total: Int)
    case finished(items: [FoundItem], inaccessible: [String], elapsed: TimeInterval)
}

struct Scanner: Sendable {
    let locations: ScanLocations
    let safety: SafetyEvaluator
    var autoSelect = true
    var discoverRegisteredApps = true
    var checkOpenFiles = true

    func events(for app: TargetApp) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let task = Task {
                await scan(app, reporting: continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func scan(_ app: TargetApp, reporting events: AsyncStream<ScanEvent>.Continuation) async {
        let start = Date()
        let registered = discoverRegisteredApps ? await Self.applicationCopies(of: app) : []
        let appURLs = Set(([app.url] + registered).compactMap(Paths.canonical).filter { !Paths.isProtected($0) })
        let appLocations = appURLs.map {
            ScanLocation(root: $0.deletingLastPathComponent(), category: .app, exactItem: $0)
        }
        let appRoots = Set(locations.applicationRoots + [app.url.deletingLastPathComponent()])
        let roots = locations.userLocations + locations.systemLocations + locations.additionalLocations(for: app)
            + appRoots.map { ScanLocation(root: $0, category: .app) } + appLocations
        events.yield(.searching(completed: 0, total: roots.count, count: 0))

        async let installedPeers = Self.peers(of: app, in: Array(appRoots))
        let (found, inaccessible) = await withTaskGroup(of: ([FoundItem], String?).self) { group in
            for root in roots {
                group.addTask { discover(app, in: root) }
            }
            var found: [String: FoundItem] = [:]
            var inaccessible = Set<String>()
            var completed = 0
            for await (items, issue) in group {
                if Task.isCancelled { group.cancelAll(); break }
                for item in items { found[item.id] = item }
                if let issue { inaccessible.insert(issue) }
                completed += 1
                events.yield(.searching(completed: completed, total: roots.count, count: found.count))
            }
            return (Array(found.values), inaccessible.sorted())
        }
        guard !Task.isCancelled else { return }

        let peers = await installedPeers
        let openPaths = checkOpenFiles ? await Self.openPaths(for: app, candidates: found) : []
        events.yield(.measuring(completed: 0, total: found.count))
        let sized = await withTaskGroup(of: FoundItem.self) { group in
            var remaining = found.makeIterator()
            for _ in 0..<4 {
                if let item = remaining.next() { group.addTask { rate(item, app: app, peers: peers, openPaths: openPaths) } }
            }
            var sized = [FoundItem]()
            for await item in group {
                if Task.isCancelled { group.cancelAll(); break }
                sized.append(item)
                events.yield(.measuring(completed: sized.count, total: found.count))
                if let next = remaining.next() { group.addTask { rate(next, app: app, peers: peers, openPaths: openPaths) } }
            }
            return sized
        }
        guard !Task.isCancelled else { return }
        let sorted = sized.sorted {
            if $0.url == app.url || $1.url == app.url {
                return $0.url == app.url && $1.url != app.url
            }
            return $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
        }
        events.yield(.finished(items: sorted, inaccessible: inaccessible, elapsed: Date().timeIntervalSince(start)))
    }

    private static func applicationCopies(of app: TargetApp) async -> [URL] {
        async let indexed = Command.run("/usr/bin/mdfind", arguments: [
            "-0", "kMDItemContentType == 'com.apple.application-bundle' && kMDItemCFBundleIdentifier == '\(app.bundleID)'"
        ], timeout: .seconds(1))
        let registered = await MainActor.run { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID) }
        guard let result = try? await indexed, result.status == 0 else { return registered }
        return registered + result.output.split(separator: "\0").map { URL(fileURLWithPath: String($0)) }
    }

    private func discover(_ app: TargetApp, in location: ScanLocation) -> ([FoundItem], String?) {
        let root = Paths.lexical(location.root)
        if let info = Paths.fileInfo(root) {
            guard info.st_mode & S_IFMT == S_IFDIR, Paths.canonical(root)?.path == root.path,
                  !Paths.isProtected(root) else { return ([], root.path) }
        } else if errno == ENOENT {
            return ([], nil)
        } else {
            return ([], root.path)
        }

        let entries: [URL]
        do {
            if let exact = location.exactItem {
                entries = [exact]
            } else {
                entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            }
        } catch let error as NSError {
            let absent = error.domain == NSCocoaErrorDomain
                && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
            return ([], absent ? nil : root.path)
        }

        let items = entries.compactMap { entry -> FoundItem? in
            guard !Task.isCancelled else { return nil }
            let url = Paths.lexical(entry)
            guard let stat = Paths.fileInfo(url) else { return nil }
            let symbolic = stat.st_mode & S_IFMT == S_IFLNK
            if location.category == .app && (url.pathExtension.lowercased() != "app" || symbolic) { return nil }
            let launchInfo = location.category.isLaunchItem && !symbolic ? AppInspector.propertyList(at: url) : nil
            guard let match = Matcher.match(url, location: location, app: app, launchInfo: launchInfo) else { return nil }
            let target = symbolic ? Self.linkTarget(at: url) : nil
            return FoundItem(url: url, location: location, identity: FileIdentity(stat), size: nil, match: match,
                             safety: .blocked, notes: [], symlinkTarget: target, isSelected: false)
        }
        return (items, nil)
    }

    private func rate(_ candidate: FoundItem, app: TargetApp, peers: [TargetApp], openPaths: Set<String>) -> FoundItem {
        var item = candidate
        let shared = Matcher.shares(item.url, location: item.location, with: app, peers: peers)
        let inUse = (item.category == .app && app.isRunning)
            || openPaths.contains { $0 == item.url.path || $0.hasPrefix(item.url.path + "/") }
        safety.evaluate(&item, app: app, shared: shared, inUse: inUse, autoSelect: autoSelect)
        if item.safety != .blocked {
            item.size = Self.allocatedSize(at: item.url)
            safety.evaluate(&item, app: app, shared: shared, inUse: inUse, autoSelect: autoSelect)
        }
        return item
    }

    static func peers(of target: TargetApp, in roots: [URL]) async -> [TargetApp] {
        await withTaskGroup(of: [TargetApp].self) { group in
            for root in roots {
                group.addTask {
                    let apps = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
                    return apps.compactMap { url in
                        guard !Task.isCancelled, url.pathExtension.lowercased() == "app",
                              let id = AppInspector.infoPlist(at: url)?["CFBundleIdentifier"] as? String,
                              id.caseInsensitiveCompare(target.bundleID) != .orderedSame else { return nil }
                        return try? AppInspector.inspect(url, signing: true, running: false)
                    }
                }
            }
            var apps = [TargetApp]()
            for await result in group { apps.append(contentsOf: result) }
            return apps
        }
    }

    static func linkTarget(at url: URL) -> URL? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else { return nil }
        return URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent().appendingPathComponent("", isDirectory: true))
            .standardizedFileURL
    }

    static func allocatedSize(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey, .isSymbolicLinkKey]
        guard let info = Paths.fileInfo(url) else { return nil }
        if info.st_mode & S_IFMT == S_IFLNK { return Int64(info.st_blocks) * 512 }
        guard let properties = try? url.resourceValues(forKeys: keys) else { return nil }
        var total = Int64(properties.totalFileAllocatedSize ?? properties.fileAllocatedSize ?? 0)
        guard properties.isDirectory == true else { return total }
        var complete = true
        guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                           errorHandler: { _, _ in complete = false; return false })
        else { return nil }
        // The enumerator treats symbolic links as leaves. Bound per-item work for very large trees.
        let deadline = ContinuousClock.now + .seconds(3)
        var count = 0
        for case let child as URL in entries {
            if count.isMultiple(of: 128), Task.isCancelled || ContinuousClock.now > deadline { return nil }
            count += 1
            guard let values = try? child.resourceValues(forKeys: keys) else { return nil }
            if values.isSymbolicLink == true {
                entries.skipDescendants()
                if let stat = Paths.fileInfo(child) { total += Int64(stat.st_blocks) * 512 }
            } else {
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return complete ? total : nil
    }

    private static func openPaths(for app: TargetApp, candidates: [FoundItem]) async -> Set<String> {
        let processIDs = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).map(\.processIdentifier)
        }
        let candidateFiles = candidates.filter {
            !$0.needsAdmin && Paths.fileInfo($0.url).map { $0.st_mode & S_IFMT == S_IFREG } == true
        }.prefix(100)
        var arguments = [String]()
        if !processIDs.isEmpty { arguments += ["-p", processIDs.map(String.init).joined(separator: ",")] }
        if !candidateFiles.isEmpty { arguments += ["--"] + candidateFiles.map { $0.url.path } }
        guard !arguments.isEmpty,
              let result = try? await Command.run("/usr/sbin/lsof", arguments: ["-nP", "-F0n"] + arguments, timeout: .seconds(1)) else {
            return []
        }
        return Set(result.output.split(separator: "\0").compactMap { field in
            let field = field.drop(while: \.isNewline)
            return field.hasPrefix("n/") ? String(field.dropFirst()) : nil
        })
    }
}
