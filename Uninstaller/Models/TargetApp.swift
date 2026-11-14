import Foundation

enum Product {
    static let bundleID = "com.uninstallerapp.Uninstaller"
    static let helperID = bundleID + ".Helper"
    static let helperPlist = helperID + ".plist"
}

struct TargetApp: Codable, Sendable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String?
    let executable: String?
    let teamID: String?
    let groups: Set<String>
    let isRunning: Bool

    var developer: String? {
        let components = bundleID.split(separator: ".")
        return components.count >= 3 ? String(components[1]) : nil
    }
}
