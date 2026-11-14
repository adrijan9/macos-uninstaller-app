import Foundation

enum RemovalMode: String, Codable, Sendable {
    case trash = "Move to Trash"
    case permanent = "Delete Permanently"
}

struct RemovedItem: Codable, Identifiable, Sendable {
    let id: UUID
    let originalURL: URL
    let trashURL: URL?
    let trashIdentity: FileIdentity?
    let size: Int64?
    let category: ItemCategory
    let needsAdmin: Bool
    var restoredAt: Date?

    init(item: FoundItem, trashURL: URL?) {
        id = UUID()
        originalURL = item.url
        self.trashURL = trashURL
        trashIdentity = trashURL.flatMap(Paths.fileInfo).map(FileIdentity.init) ?? (trashURL == nil ? nil : item.identity)
        size = item.size
        category = item.category
        needsAdmin = item.needsAdmin
    }
}

struct HistoryEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let app: TargetApp
    let mode: RemovalMode
    var items: [RemovedItem]
}

actor HistoryStore {
    let url: URL

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/\(Product.bundleID)/History.json")) {
        self.url = url
    }

    func entries() throws -> [HistoryEntry] {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode([HistoryEntry].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func append(_ item: RemovedItem, to entry: HistoryEntry) throws {
        var rows = try entries()
        if let index = rows.firstIndex(where: { $0.id == entry.id }) {
            rows[index].items.append(item)
        } else {
            var entry = entry
            entry.items = [item]
            rows.insert(entry, at: 0)
        }
        try save(rows)
    }

    func markRestored(_ id: UUID, from entryID: UUID) throws {
        var rows = try entries()
        guard let entry = rows.firstIndex(where: { $0.id == entryID }),
              let item = rows[entry].items.firstIndex(where: { $0.id == id }) else {
            throw UninstallerError.message("The restored item is missing from history.")
        }
        rows[entry].items[item].restoredAt = Date()
        try save(rows)
    }

    private func save(_ rows: [HistoryEntry]) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(to: url, options: .atomic)
    }
}
