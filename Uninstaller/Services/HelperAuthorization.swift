import Foundation
import Security

enum HelperAuthorization {
    static func withAdminRight(_ authorization: AuthorizationRef, interactive: Bool) -> OSStatus {
        "system.privilege.admin".withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { item in
                var rights = AuthorizationRights(count: 1, items: item)
                var flags: AuthorizationFlags = [.extendRights]
                if interactive { flags.insert(.interactionAllowed) }
                return AuthorizationCopyRights(authorization, &rights, nil, flags, nil)
            }
        }
    }

    static func requirement(identifier: String, teamID: String) -> String? {
        guard teamID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { return nil }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}
