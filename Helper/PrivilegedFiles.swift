import Darwin
import Foundation

actor PrivilegedFiles {
    private struct Receipt: Codable {
        let path: String
        let bundleID: String
        let identity: FileIdentity
    }

    private let rootTrash = URL(fileURLWithPath: "/private/var/root/.Trash", isDirectory: true)
    private let files = FileManager.default

    func perform(_ request: PrivilegedRequest, uid: uid_t) async throws -> URL? {
        guard request.path.hasPrefix("/"), let identity = request.identity else {
            throw UninstallerError.message("The request is missing the original file identity.")
        }
        let path = URL(fileURLWithPath: request.path)
        let parent = path.deletingLastPathComponent()
        let home = URL(fileURLWithPath: "/private/var/root")
        let allowed = ScanLocations(home: home).systemLocations
        let safety = SafetyEvaluator(home: home, ownBundle: nil)
        guard path.path == request.path, !request.path.utf8.contains(0),
              let location = allowed.first(where: { $0.root.path == parent.path }),
              safety.blockReason(for: path, in: location) == nil else {
            throw UninstallerError.message("The helper rejected a path outside its writable allow-list.")
        }
        let parentFD = try openDirectory(parent, privateToRoot: false)
        defer { close(parentFD) }
        let trash = try userTrash(uid: uid)
        switch request.action {
        case .move:
            let app = try AppInspector.inspect(URL(fileURLWithPath: request.appPath), signing: false, running: false)
            guard app.bundleID == request.bundleID, let info = try? readInfo(path.lastPathComponent, at: parentFD),
                  Self.canMove(info, identity: identity),
                  Matcher.match(path, location: location, app: app,
                                launchInfo: location.category.isLaunchItem ? AppInspector.propertyList(at: path) : nil)
                    .map({ $0.confidence >= 0.9 }) == true else {
                throw UninstallerError.message("The helper requires an unchanged file that directly matches the app.")
            }
            try await LaunchItem.unload(path, category: location.category, app: app, uid: uid, domain: .system)
            guard safety.blockReason(for: path, in: location) == nil,
                  Self.canMove(try readInfo(path.lastPathComponent, at: parentFD), identity: identity) else {
                throw UninstallerError.message("The system file changed after the scan.")
            }
            return try move(path: path, parentFD: parentFD, trash: trash,
                            receipt: Receipt(path: path.path, bundleID: app.bundleID, identity: identity))
        case .restore:
            guard let trashPath = request.trashPath else { throw UninstallerError.message("Missing Trash path.") }
            try restore(source: URL(fileURLWithPath: trashPath), in: trash, destination: path, parentFD: parentFD,
                        expected: Receipt(path: path.path, bundleID: request.bundleID, identity: identity))
            return nil
        }
    }

    private static func canMove(_ info: stat, identity: FileIdentity) -> Bool {
        let type = info.st_mode & S_IFMT
        return FileIdentity(info) == identity && info.st_uid == 0 && info.st_flags & UInt32(SF_RESTRICTED) == 0
            && (type == S_IFREG || type == S_IFDIR)
    }

    private func userTrash(uid: uid_t) throws -> URL {
        let product = rootTrash.appendingPathComponent(Product.bundleID, isDirectory: true)
        let user = product.appendingPathComponent(String(uid), isDirectory: true)
        for directory in [rootTrash, product, user] {
            if mkdir(directory.path, 0o700) != 0, errno != EEXIST { throw posixError() }
            let fd = try openDirectory(directory, privateToRoot: true)
            close(fd)
        }
        return user
    }

    private func move(path: URL, parentFD: Int32, trash: URL, receipt: Receipt) throws -> URL {
        let directory = trash.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard mkdir(directory.path, 0o700) == 0 else { throw posixError() }
        do {
            let fd = try openDirectory(directory, privateToRoot: true)
            defer { close(fd) }
            let output = try JSONEncoder().encode(receipt)
            try output.write(to: directory.appendingPathComponent("receipt.json"), options: .atomic)
            guard renameatx_np(parentFD, path.lastPathComponent, fd, "item", UInt32(RENAME_EXCL)) == 0 else {
                throw posixError()
            }
            return directory.appendingPathComponent("item")
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    private func restore(source: URL, in trash: URL, destination: URL, parentFD: Int32, expected: Receipt) throws {
        let directory = source.deletingLastPathComponent()
        guard source.lastPathComponent == "item", directory.deletingLastPathComponent().path == trash.path,
              UUID(uuidString: directory.lastPathComponent) != nil else {
            throw UninstallerError.message("The original item is no longer in the administrator Trash.")
        }
        let fd = try openDirectory(directory, privateToRoot: true)
        defer { close(fd) }
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: directory.appendingPathComponent("receipt.json")))
        guard receipt.path == expected.path, receipt.bundleID == expected.bundleID, receipt.identity == expected.identity,
              Self.canMove(try readInfo("item", at: fd), identity: receipt.identity) else {
            throw UninstallerError.message("The administrator Trash record did not match the original file.")
        }
        guard renameatx_np(fd, "item", parentFD, destination.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else {
            throw posixError()
        }
        try? files.removeItem(at: directory)
    }

    private func openDirectory(_ url: URL, privateToRoot: Bool) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw posixError() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == 0 else {
            close(fd)
            throw UninstallerError.message("The helper requires a root-owned folder.")
        }
        let writable = info.st_mode & 0o022 != 0
        let sticky = info.st_mode & S_ISVTX != 0
        guard privateToRoot ? info.st_mode & 0o077 == 0 : (!writable || sticky) else {
            close(fd)
            throw UninstallerError.message("The helper requires a root-owned folder with restricted write permissions.")
        }
        return fd
    }

    private func readInfo(_ name: String, at fd: Int32) throws -> stat {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        return info
    }

    private func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
