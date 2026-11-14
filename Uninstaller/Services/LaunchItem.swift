import Darwin
import Foundation

enum LaunchItem {
    enum Domain { case user, system }

    static func isProtected(_ label: String) -> Bool {
        Paths.isApple(label) || Paths.isOwn(label)
    }

    static func unload(_ url: URL, category: ItemCategory, app: TargetApp, uid: uid_t, domain: Domain) async throws {
        guard category.isLaunchItem else { return }
        guard let info = AppInspector.propertyList(at: url), let label = info["Label"] as? String,
              label.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            throw UninstallerError.message("The launch item has no valid service label.")
        }
        guard !isProtected(label) else {
            throw UninstallerError.message("This launch service is protected.")
        }
        let launchDomain = category == .launchDaemon ? "system" : "gui/\(uid)"
        let service = "\(launchDomain)/\(label)"
        let probe = try await Command.run("/bin/launchctl", arguments: ["print", service])
        if probe.status != 0 {
            let output = probe.output.lowercased()
            if output.contains("could not find service") || output.contains("could not find domain") { return }
            throw UninstallerError.message("Could not check \(label): \(probe.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        // launchctl print identifies the plist launchd loaded. A matching label alone is insufficient.
        let configuredPath = probe.output.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }.first { $0.hasPrefix("path = ") }.map { String($0.dropFirst("path = ".count)) }
        guard let configuredPath, Paths.canonical(URL(fileURLWithPath: configuredPath))?.path == url.path else {
            throw UninstallerError.message("A different file provides the running service \(label).")
        }
        let executable = info["Program"] as? String ?? (info["ProgramArguments"] as? [String])?.first
        let linked = executable.map { $0 == app.url.path || $0.hasPrefix(app.url.path + "/") } ?? false
        guard linked || Matcher.belongs(label.lowercased(), to: app.bundleID.lowercased()),
              category != .launchDaemon || domain == .system else {
            throw UninstallerError.message("Could not safely identify \(label) as a service for this app.")
        }
        let result = try await Command.run("/bin/launchctl", arguments: ["bootout", service])
        guard result.status == 0 else {
            throw UninstallerError.message("Could not unload \(label): \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}
