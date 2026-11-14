import Foundation
import Security
import ServiceManagement

enum HelperClient {
    static var service: SMAppService { .daemon(plistName: Product.helperPlist) }
    private static let helperRequirement: String? = {
        let signature = AppInspector.signingInfo(at: Bundle.main.bundleURL)
        guard let team = signature[kSecCodeInfoTeamIdentifier as String] as? String else { return nil }
        return HelperAuthorization.requirement(identifier: Product.helperID, teamID: team)
    }()

    static var hasTeamSignature: Bool { helperRequirement != nil }

    @MainActor static func enable() throws {
        guard hasTeamSignature else {
            throw UninstallerError.message("The app and helper must be signed by the same Apple Developer team.")
        }
        switch service.status {
        case .enabled: return
        case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
        default:
            try service.register()
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    static func authorize() throws -> Data {
        guard hasTeamSignature else {
            throw UninstallerError.message("Install a Developer ID-signed build to use the administrator helper.")
        }
        guard service.status == .enabled else {
            throw UninstallerError.message("Enable the administrator helper in Settings, then try again.")
        }
        var reference: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &reference) == errAuthorizationSuccess, let reference else {
            throw UninstallerError.message("Could not open the administrator authorization prompt.")
        }
        defer { AuthorizationFree(reference, []) }
        guard HelperAuthorization.withAdminRight(reference, interactive: true) == errAuthorizationSuccess else {
            throw UninstallerError.message("Administrator authorization was declined.")
        }
        var form = AuthorizationExternalForm()
        guard AuthorizationMakeExternalForm(reference, &form) == errAuthorizationSuccess else {
            throw UninstallerError.message("Could not send administrator authorization to the helper.")
        }
        return withUnsafeBytes(of: form) { Data($0) }
    }

    static func perform(_ request: PrivilegedRequest, authorization: Data) async throws -> URL? {
        guard let requirement = helperRequirement else {
            throw UninstallerError.message("The app and helper must be signed by the same Apple Developer team.")
        }
        let payload = try JSONEncoder().encode(request)
        return try await withCheckedThrowingContinuation { continuation in
            let connection = NSXPCConnection(machServiceName: Product.helperID, options: .privileged)
            let pending = PendingReply(connection: connection, continuation: continuation)
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: PrivilegedService.self)
            connection.interruptionHandler = { pending.fail("The administrator helper disconnected.") }
            connection.invalidationHandler = { pending.fail("The administrator helper is unavailable.") }
            connection.resume()
            let proxy = connection.remoteObjectProxyWithErrorHandler { pending.fail($0.localizedDescription) }
            guard let service = proxy as? PrivilegedService else {
                pending.fail("Could not connect to the administrator helper.")
                return
            }
            service.perform(payload, authorization: authorization) { path, error in
                if let error { pending.fail(error) }
                else { pending.finish(.success(path.map { URL(fileURLWithPath: $0) })) }
            }
        }
    }

    private final class PendingReply: @unchecked Sendable {
        private let lock = NSLock()
        private let connection: NSXPCConnection
        private var continuation: CheckedContinuation<URL?, Error>?

        init(connection: NSXPCConnection, continuation: CheckedContinuation<URL?, Error>) {
            self.connection = connection
            self.continuation = continuation
        }

        func fail(_ message: String) { finish(.failure(UninstallerError.message(message))) }

        func finish(_ result: Result<URL?, Error>) {
            let callback = lock.withLock {
                let callback = continuation
                continuation = nil
                return callback
            }
            guard let callback else { return }
            connection.invalidate()
            callback.resume(with: result)
        }
    }
}
