import Foundation
import Security

private final class Listener: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        guard uid >= 501, uid != UInt32.max else { return false }
        connection.exportedInterface = NSXPCInterface(with: PrivilegedService.self)
        connection.exportedObject = Worker(uid: uid)
        connection.resume()
        return true
    }
}

private final class Worker: NSObject, PrivilegedService {
    private static let operations = PrivilegedFiles()
    let uid: uid_t

    init(uid: uid_t) { self.uid = uid }

    func perform(_ payload: Data, authorization: Data, reply: @escaping (String?, String?) -> Void) {
        let uid = uid
        Task {
            do {
                try Self.check(authorization)
                guard payload.count <= 16_384 else { throw UninstallerError.message("The request is too large.") }
                let request = try JSONDecoder().decode(PrivilegedRequest.self, from: payload)
                let result = try await Self.operations.perform(request, uid: uid)
                reply(result?.path, nil)
            } catch {
                reply(nil, error.localizedDescription)
            }
        }
    }

    private static func check(_ data: Data) throws {
        var form = AuthorizationExternalForm()
        guard data.count == MemoryLayout.size(ofValue: form) else {
            throw UninstallerError.message("The administrator authorization is invalid.")
        }
        _ = withUnsafeMutableBytes(of: &form) { data.copyBytes(to: $0) }
        var reference: AuthorizationRef?
        guard AuthorizationCreateFromExternalForm(&form, &reference) == errAuthorizationSuccess,
              let reference else {
            throw UninstallerError.message("The administrator authorization expired.")
        }
        defer { AuthorizationFree(reference, []) }
        guard HelperAuthorization.withAdminRight(reference, interactive: false) == errAuthorizationSuccess else {
            throw UninstallerError.message("The administrator authorization expired.")
        }
    }
}

let executable = URL(fileURLWithPath: CommandLine.arguments[0])
let signature = AppInspector.signingInfo(at: executable)
guard geteuid() == 0, let team = signature[kSecCodeInfoTeamIdentifier as String] as? String,
      let requirement = HelperAuthorization.requirement(identifier: Product.bundleID, teamID: team) else {
    exit(EXIT_FAILURE)
}
private let delegate = Listener()
let listener = NSXPCListener(machServiceName: Product.helperID)
listener.setConnectionCodeSigningRequirement(requirement)
listener.delegate = delegate
listener.resume()
dispatchMain()
