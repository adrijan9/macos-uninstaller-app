import Foundation

@objc protocol PrivilegedService {
    func perform(_ payload: Data, authorization: Data, reply: @escaping (String?, String?) -> Void)
}

struct PrivilegedRequest: Codable {
    enum Action: String, Codable { case move, restore }

    let action: Action
    let path: String
    let trashPath: String?
    let identity: FileIdentity?
    let appPath: String
    let bundleID: String

    static func move(_ item: FoundItem, app: TargetApp) -> Self {
        Self(action: .move, path: item.url.path, trashPath: nil, identity: item.identity,
             appPath: app.url.path, bundleID: app.bundleID)
    }

    static func restore(_ item: RemovedItem, app: TargetApp, source: URL, identity: FileIdentity) -> Self {
        Self(action: .restore, path: item.originalURL.path, trashPath: source.path, identity: identity,
             appPath: app.url.path, bundleID: app.bundleID)
    }
}
