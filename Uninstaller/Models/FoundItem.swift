import Darwin
import Foundation

enum SafetyLevel: String, Sendable {
    case safe = "Safe"
    case review = "Review"
    case risky = "Risky"
    case blocked = "Blocked"
}

enum ItemCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case app = "Applications"
    case preferences = "Preferences"
    case appSupport = "Application Support"
    case caches = "Caches"
    case containers = "Containers"
    case groupContainers = "Group Containers"
    case logs = "Logs"
    case launchAgent = "Launch Agents"
    case launchDaemon = "Launch Daemons"
    case helperTool = "Privileged Helper Tools"
    case savedState = "Saved Application State"
    case cookies = "Cookies"
    case webData = "Web Data"
    case scripts = "Application Scripts"
    case extensionFiles = "Extensions"
    case receipts = "Receipts"
    case other = "Other"

    var id: Self { self }
    var isLaunchItem: Bool { self == .launchAgent || self == .launchDaemon }
}

struct FileIdentity: Codable, Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let createdAt: Int64
    let createdNanoseconds: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        createdAt = Int64(info.st_birthtimespec.tv_sec)
        createdNanoseconds = info.st_birthtimespec.tv_nsec
    }
}

struct FoundItem: Identifiable, Sendable {
    var id: String { url.path }
    let url: URL
    let location: ScanLocation
    var category: ItemCategory { location.category }
    let identity: FileIdentity?
    var size: Int64?
    let match: Match
    var safety: SafetyLevel
    var notes: [String]
    let symlinkTarget: URL?
    var isSelected: Bool
    var needsAdmin: Bool { location.needsAdmin }
}
