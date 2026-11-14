import Foundation

struct Match: Sendable {
    let confidence: Double
    let reason: String
}

enum Matcher {
    static func match(_ url: URL, location: ScanLocation, app: TargetApp, launchInfo: [String: Any]? = nil) -> Match? {
        let name = url.lastPathComponent.lowercased()
        let id = app.bundleID.lowercased()

        if location.category == .app {
            guard AppInspector.infoPlist(at: url)?["CFBundleIdentifier"] as? String == app.bundleID else { return nil }
            return Match(confidence: 1, reason: url == app.url ? "Selected application" : "Same bundle identifier")
        }
        if location.category == .other && location.exactItem != nil {
            return Match(confidence: 0.3, reason: "Dotfile matches the app name")
        }
        if location.category == .other, belongs(name, to: id)
            || name == app.name.lowercased()
            || name == app.url.deletingPathExtension().lastPathComponent.lowercased() {
            return Match(confidence: 0.3, reason: "Configuration name matches the app")
        }
        if belongs(name, to: id) {
            return Match(confidence: 1, reason: "Matches the bundle identifier")
        }
        if location.category == .logs && name.hasPrefix(id + "-") {
            return Match(confidence: 0.9, reason: "Diagnostic report matches the bundle identifier")
        }
        if location.category == .groupContainers {
            let parts = name.split(separator: ".")
            let teamMatches = parts.first.map(String.init) == app.teamID?.lowercased()
            let suffix = parts.dropFirst().joined(separator: ".")
            let shortID = id.split(separator: ".").last.map(String.init) ?? id
            if app.groups.contains(where: { $0.lowercased() == name }) {
                return Match(confidence: 0.9, reason: "App declares this group")
            }
            if name.contains(id) || (teamMatches && belongs(suffix, to: shortID)) {
                return Match(confidence: 0.9, reason: "Group name matches the app identifier")
            }
        }
        if location.category.isLaunchItem, let launchInfo {
            let label = (launchInfo["Label"] as? String)?.lowercased() ?? ""
            let program = launchInfo["Program"] as? String
            let arguments = launchInfo["ProgramArguments"] as? [String] ?? []
            let references = [program].compactMap { $0 } + arguments
            if belongs(label, to: id) || references.contains(where: {
                belongs($0.lowercased(), to: id) || $0 == app.url.path || $0.hasPrefix(app.url.path + "/")
            }) {
                return Match(confidence: 0.9, reason: "Launch configuration references the app")
            }
        }
        let names = Set([app.name, app.url.deletingPathExtension().lastPathComponent].map { $0.lowercased() })
        if name == app.developer?.lowercased() {
            return Match(confidence: 0.3, reason: "Vendor folder may contain data for multiple apps")
        }
        if names.contains(name) {
            return Match(confidence: 0.7, reason: "Matches the app name")
        }
        if name == app.executable?.lowercased(), !name.isEmpty {
            return Match(confidence: 0.6, reason: "Matches the executable name")
        }
        if names.contains(where: { $0.count >= 3 && name.contains($0) }) {
            return Match(confidence: 0.3, reason: "Contains the app name")
        }
        return nil
    }

    static func shares(_ url: URL, location: ScanLocation, with app: TargetApp, peers: [TargetApp]) -> Bool {
        guard location.category != .app else { return false }
        let name = url.lastPathComponent.lowercased()
        return peers.contains { peer in
            let id = peer.bundleID.lowercased()
            return belongs(name, to: id)
                || belongs(id, to: name)
                || (location.category == .groupContainers && (
                    peer.groups.contains { $0.lowercased() == name }
                    || name.contains(id)
                    || (!app.groups.contains { $0.lowercased() == name } && peer.teamID != nil && peer.teamID == app.teamID)
                ))
                || (name == peer.developer?.lowercased() && name == app.developer?.lowercased())
                || peer.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    static func belongs(_ name: String, to id: String) -> Bool {
        !id.isEmpty && (name == id || name.hasPrefix(id + "."))
    }
}
