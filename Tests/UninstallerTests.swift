import Foundation
import XCTest
@testable import Uninstaller

final class UninstallerTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!
    private var locations: ScanLocations!
    private var safety: SafetyEvaluator!
    private var app: TargetApp!

    override func setUpWithError() throws {
        let temporary = try XCTUnwrap(Paths.canonical(files.temporaryDirectory))
        root = temporary.appendingPathComponent("UninstallerTests-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let system = root.appendingPathComponent("SystemLibrary", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        for directory in [home, system, apps] { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
        locations = ScanLocations(home: home, systemLibrary: system, systemApplications: apps)
        safety = SafetyEvaluator(home: home, ownBundle: apps.appendingPathComponent("Uninstaller.app"))
        let bundle = try makeApp("Sample App", id: "com.example.sample", at: apps)
        app = try AppInspector.inspect(bundle, signing: false, running: false)
    }

    override func tearDownWithError() throws {
        if let root { try files.removeItem(at: root) }
    }

    func testReadsApplicationMetadataAndRejectsInvalidBundles() throws {
        XCTAssertEqual(app.name, "Sample App")
        XCTAssertEqual(app.version, "2.3")
        XCTAssertEqual(app.developer, "example")
        XCTAssertEqual(app.executable, "sample-exec")
        for id in ["", "com.apple.Sample", "COM.APPLE.Sample", Product.bundleID, "com.example/other", "com.example.bad\n"] {
            let bundle = try makeApp(UUID().uuidString, id: id, at: locations.systemApplications)
            XCTAssertThrowsError(try AppInspector.inspect(bundle, signing: false, running: false), id)
        }
        XCTAssertThrowsError(try AppInspector.inspect(root))
    }

    func testMatcherScoresNamesGroupsAndLaunchConfigurations() throws {
        let cache = try location(.caches)
        XCTAssertEqual(match("com.example.sample", in: cache)?.confidence, 1)
        XCTAssertEqual(match("com.example.sample.settings.plist", in: cache)?.confidence, 1)
        XCTAssertNil(match("com.example.sampleother", in: cache))
        XCTAssertEqual(match("SAMPLE APP", in: cache)?.confidence, 0.7)
        XCTAssertEqual(match("sample-exec", in: cache)?.confidence, 0.6)
        XCTAssertEqual(match("Example", in: cache)?.confidence, 0.3)
        XCTAssertEqual(match("Old Sample App Backup", in: cache)?.confidence, 0.3)
        XCTAssertEqual(match("ABCDE12345.group.com.example.sample", in: try location(.groupContainers))?.confidence, 0.9)
        let agent = try location(.launchAgent)
        let helper = agent.root.appendingPathComponent("helper.plist")
        let references = ["ProgramArguments": [app.url.path + "/Contents/MacOS/helper", "--background"]]
        XCTAssertEqual(Matcher.match(helper, location: agent, app: app, launchInfo: references)?.confidence, 0.9)
        XCTAssertNil(Matcher.match(helper, location: agent, app: app,
                                    launchInfo: ["Program": app.url.path + ".backup/other"]))
    }

    func testScanFindsKnownLocationsAndKeepsUncertainItemsUnchecked() async throws {
        let support = try location(.appSupport)
        let caches = try location(.caches)
        let groups = try location(.groupContainers)
        let preferences = try XCTUnwrap(locations.userLocations.first { $0.root.lastPathComponent == "ByHost" })
        let receipts = try location(.receipts, system: true)
        let daemon = try location(.launchDaemon, system: true)
        let named = try write("Sample App", at: support.root)
        let vendor = try write("example", at: support.root)
        let shared = try write("com.example.sample.shared", at: caches.root)
        let group = try write("group.com.example.sample", at: groups.root)
        let exact = try write("com.example.sample.123.plist", at: preferences.root)
        let receipt = try write("com.example.sample.bom", at: receipts.root)
        let administrative = try write("com.example.sample.plist", at: daemon.root)
        let unrelated = try write("com.other.unrelated", at: caches.root)
        let copy = try makeApp("Sample Copy", id: app.bundleID, at: locations.systemApplications)
        _ = try makeApp("Peer", id: "com.example.sample.shared", at: locations.systemApplications)
        let items = try await scan()
        let byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.url.path, $0) })
        XCTAssertEqual(byPath[app.url.path]?.safety, .safe)
        XCTAssertEqual(byPath[copy.path]?.safety, .review)
        XCTAssertEqual(byPath[named.path]?.safety, .review)
        XCTAssertEqual(byPath[vendor.path]?.safety, .risky)
        XCTAssertEqual(byPath[shared.path]?.safety, .risky)
        XCTAssertEqual(byPath[group.path]?.safety, .safe)
        XCTAssertEqual(byPath[exact.path]?.isSelected, true)
        XCTAssertEqual(byPath[exact.path]?.size != nil, true)
        XCTAssertEqual(byPath[receipt.path]?.safety, .blocked)
        XCTAssertEqual(byPath[administrative.path]?.needsAdmin, true)
        XCTAssertEqual(byPath[administrative.path]?.safety, .risky)
        XCTAssertEqual(Set(items.filter(\.isSelected).map(\.id)), [app.url.path, group.path, exact.path])
        XCTAssertNil(byPath[unrelated.path])
        let noSelection = try await scan(autoSelect: false)
        XCTAssertFalse(noSelection.contains(where: \.isSelected))
    }

    func testHardBlocksSystemPathsProtectedUserFoldersAndTheUninstaller() {
        for path in ["/System/Applications/Safari.app", "/usr/local/bin/sample", "/bin/sample", "/sbin/sample",
                     "/private/etc/sample", "/etc/sample", "/Library/Apple/sample", "/library/apple/sample",
                     "/Library/Preferences/com.apple.sample.plist", "/Library/Caches/\(Product.bundleID)"] {
            let url = URL(fileURLWithPath: path)
            XCTAssertTrue(Paths.isProtected(url), path)
            let root = ScanLocation(root: url.deletingLastPathComponent(), category: .other)
            XCTAssertNotNil(safety.blockReason(for: url, in: root), path)
        }

        for folder in ["Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Library", ".Trash", ".ssh"] {
            let url = locations.home.appendingPathComponent(folder)
            XCTAssertNotNil(safety.blockReason(for: url, in: ScanLocation(root: locations.home, category: .other)), folder)
        }
        XCTAssertTrue(Paths.isProtectedUserFolder(locations.home, home: locations.home))
    }

    func testBlocksProtectedLaunchLabelsEvenWhenTheFilenameMatches() async throws {
        let agents = try location(.launchAgent)
        let url = try write(app.bundleID + ".plist", at: agents.root)
        let data = try PropertyListSerialization.data(fromPropertyList: ["Label": "com.apple.example"],
                                                      format: .xml, options: 0)
        try data.write(to: url)
        let items = try await scan()
        let item = try XCTUnwrap(items.first { $0.url == url })
        XCTAssertEqual(item.safety, .blocked)
        XCTAssertFalse(item.isSelected)
    }

    func testBlocksEscapingAndDanglingSymlinksAndSkipsSymlinkedScanRoots() async throws {
        let caches = try location(.caches)
        let documents = locations.home.appendingPathComponent("Documents")
        try files.createDirectory(at: documents, withIntermediateDirectories: true)
        let safeTarget = try write("unrelated", at: caches.root)
        let safeLink = caches.root.appendingPathComponent("com.example.sample.internal")
        let escapeLink = caches.root.appendingPathComponent("com.example.sample.escape")
        let dangling = caches.root.appendingPathComponent("com.example.sample.dangling")
        try files.createSymbolicLink(at: safeLink, withDestinationURL: safeTarget)
        try files.createSymbolicLink(at: escapeLink, withDestinationURL: documents)
        try files.createSymbolicLink(at: dangling, withDestinationURL: caches.root.appendingPathComponent("missing"))
        let support = try location(.appSupport)
        try files.createSymbolicLink(at: support.root, withDestinationURL: documents)
        let hidden = try write(app.bundleID, at: documents)
        let items = try await scan()
        let byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        XCTAssertEqual(byPath[safeLink.path]?.safety, .risky)
        XCTAssertEqual(byPath[escapeLink.path]?.safety, .blocked)
        XCTAssertEqual(byPath[dangling.path]?.safety, .blocked)
        XCTAssertNil(byPath[hidden.path])
        XCTAssertNil(byPath[support.root.appendingPathComponent(app.bundleID).path])
        XCTAssertNotNil(safety.blockReason(for: safeTarget, in: support))
        XCTAssertNotNil(safety.blockReason(for: caches.root.appendingPathComponent("../Preferences/" + app.bundleID), in: caches))
    }

    func testRemoverRejectsBlockedReplacedAndNewlySymlinkedItems() async throws {
        let caches = try location(.caches)
        let itemURL = try write(app.bundleID, at: caches.root)
        let items = try await scan()
        let item = try XCTUnwrap(items.first { $0.url == itemURL })
        XCTAssertTrue(item.isSelected)
        let remover = Remover(locations: locations, safety: safety)
        var blocked = item
        blocked.safety = .blocked
        await assertFailure { _ = try await remover.remove(blocked, app: self.app, mode: .permanent) }

        let parked = caches.root.appendingPathComponent("parked")
        try files.moveItem(at: itemURL, to: parked)
        _ = try write(app.bundleID, at: caches.root)
        await assertFailure { _ = try await remover.remove(item, app: self.app, mode: .permanent) }
        XCTAssertTrue(files.fileExists(atPath: itemURL.path))

        let other = root.appendingPathComponent("Replacement")
        try files.moveItem(at: caches.root, to: other)
        try files.createSymbolicLink(at: caches.root, withDestinationURL: other)
        await assertFailure { _ = try await remover.remove(item, app: self.app, mode: .permanent) }
        XCTAssertTrue(files.fileExists(atPath: other.appendingPathComponent(parked.lastPathComponent).path))
    }

    func testLargeItemsAndUnavailableSizesNeedReview() async throws {
        let caches = try location(.caches)
        let url = try write(app.bundleID, at: caches.root)
        let items = try await scan()
        var item = try XCTUnwrap(items.first { $0.url == url })
        for size in [SafetyEvaluator.largeSize, nil] {
            item.size = size
            safety.evaluate(&item, app: app, shared: false, inUse: false, autoSelect: true)
            XCTAssertEqual(item.safety, .review)
            XCTAssertFalse(item.isSelected)
        }
    }

    func testTrashesAndRestoresFixtureWithoutOverwriting() async throws {
        let items = try await scan()
        let item = try XCTUnwrap(items.first { $0.url == app.url })
        let home = files.homeDirectoryForCurrentUser
        let restoreLocations = ScanLocations(home: Paths.canonical(home) ?? home)
        let remover = Remover(locations: restoreLocations, safety: safety)
        let removed = try await remover.remove(item, app: app, mode: .trash)
        let trashURL = try XCTUnwrap(removed.trashURL)
        defer { try? files.removeItem(at: trashURL) }
        XCTAssertFalse(files.fileExists(atPath: item.url.path))
        XCTAssertTrue(files.fileExists(atPath: trashURL.path))

        try files.createDirectory(at: item.url, withIntermediateDirectories: false)
        await assertFailure { try await remover.restore(removed, app: self.app) }
        try files.removeItem(at: item.url)
        try await remover.restore(removed, app: app)
        XCTAssertFalse(files.fileExists(atPath: trashURL.path))
        XCTAssertTrue(files.fileExists(atPath: item.url.path))
    }

    func testHistoryPersistsRemovalAndRestore() async throws {
        let file = root.appendingPathComponent("Support/History.json")
        let store = HistoryStore(url: file)
        let initial = try await store.entries()
        XCTAssertTrue(initial.isEmpty)

        let items = try await scan()
        let item = try XCTUnwrap(items.first { $0.url == app.url })
        let entry = HistoryEntry(id: UUID(), date: Date(), app: app, mode: .trash, items: [])
        let removed = RemovedItem(item: item, trashURL: nil)
        try await store.append(removed, to: entry)
        try await store.markRestored(removed.id, from: entry.id)

        let stored = try await HistoryStore(url: file).entries()
        XCTAssertEqual(stored.first?.app.bundleID, app.bundleID)
        XCTAssertEqual(stored.first?.items.first?.originalURL.path, app.url.path)
        XCTAssertNotNil(stored.first?.items.first?.restoredAt)
    }

    private func location(_ category: ItemCategory, system: Bool = false) throws -> ScanLocation {
        try XCTUnwrap((system ? locations.systemLocations : locations.userLocations).first { $0.category == category })
    }

    private func match(_ name: String, in location: ScanLocation) -> Match? {
        Matcher.match(location.root.appendingPathComponent(name), location: location, app: app)
    }

    private func scan(autoSelect: Bool = true) async throws -> [FoundItem] {
        let scanner = Scanner(locations: locations, safety: safety, autoSelect: autoSelect,
                              discoverRegisteredApps: false, checkOpenFiles: false)
        for await event in scanner.events(for: app) {
            if case let .finished(items, _, _) = event { return items }
        }
        XCTFail("Scan did not finish")
        return []
    }

    private func assertFailure(_ action: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await action()
            XCTFail("Expected an error", file: file, line: line)
        } catch {}
    }

    private func write(_ name: String, at root: URL) throws -> URL {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: path)
        return path
    }

    private func makeApp(_ name: String, id: String, at root: URL) throws -> URL {
        let app = root.appendingPathComponent(name + ".app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": "2.3", "CFBundleExecutable": "sample-exec"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }
}
