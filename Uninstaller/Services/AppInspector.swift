import AppKit
import Foundation
import Security

enum UninstallerError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): text
        }
    }
}

enum AppInspector {
    static func inspect(_ input: URL, signing: Bool = true, running: Bool = true) throws -> TargetApp {
        let raw = Paths.lexical(input)
        guard input.isFileURL, raw.pathExtension.lowercased() == "app",
              let url = Paths.canonical(raw),
              url.pathExtension.lowercased() == "app",
              let info = infoPlist(at: url),
              let id = info["CFBundleIdentifier"] as? String,
              id.range(of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil else {
            throw UninstallerError.message("Choose a valid macOS application bundle with a bundle identifier.")
        }
        guard !Paths.isProtected(raw), !Paths.isProtected(url), !Paths.isApple(id),
              !Paths.isOwn(id), info["CFBundlePackageType"] as? String ?? "APPL" == "APPL" else {
            throw UninstallerError.message("Apple apps, protected applications, and Uninstaller cannot be removed.")
        }

        let signature = signing ? signingInfo(at: url) : [:]
        let entitlements = signature[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        let localizedInfo = Bundle(url: url)?.localizedInfoDictionary
        let name = localizedInfo?["CFBundleDisplayName"] as? String ?? info["CFBundleDisplayName"] as? String
            ?? localizedInfo?["CFBundleName"] as? String ?? info["CFBundleName"] as? String
        return TargetApp(
            url: url, name: name.flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent,
            bundleID: id, version: info["CFBundleShortVersionString"] as? String,
            executable: info["CFBundleExecutable"] as? String,
            teamID: signature[kSecCodeInfoTeamIdentifier as String] as? String, groups: Set(groups),
            isRunning: running && !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        )
    }

    static func infoPlist(at app: URL) -> [String: Any]? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard Paths.fileInfo(app).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true,
              let canonical = Paths.canonical(plist), Paths.isInside(canonical, app) else { return nil }
        return propertyList(at: plist)
    }

    static func propertyList(at url: URL) -> [String: Any]? {
        guard let info = Paths.fileInfo(url), info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= 2_000_000,
              let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    static func signingInfo(at url: URL) -> [String: Any] {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess else { return [:] }
        return info as? [String: Any] ?? [:]
    }
}
