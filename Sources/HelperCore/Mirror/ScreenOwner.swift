#if os(macOS)
import Foundation
import OpenDirectory

/// Whether a login to this Mac can only have been made by the person whose screen Screon would show.
///
/// The relay sees that a login was accepted, not whose it was: the name is encrypted for the Mac. Screen Sharing would give another account its
/// own desktop, while the video always shows the desktop Screon runs on. So there is video only where nobody else can log in.
public enum ScreenOwner {
    /// What tells an account someone can log in to from one that only owns files and processes. A low number does not: administrators hidden by a
    /// company's management, and root once it is enabled, are below 500 and have a password.
    struct Account {
        var id: Int
        /// The ways to prove who one is (`AuthenticationAuthority`). An account of the system has none.
        var hasAuthentication: Bool
        /// The old password field; "*" matches no password. Nil when it is missing or could not be read.
        var password: String?

        var canLogIn: Bool { hasAuthentication || password != "*" }
    }

    static func isOnlyAccount(own: Int, accounts: [Account], directories: [String]) -> Bool {
        own >= 500 && !directories.isEmpty && directories.allSatisfy { $0.hasPrefix("/Local/") }
            && accounts.filter(\.canLogIn).map(\.id) == [own]
    }

    /// False also when the accounts cannot be read.
    public static func isOnlyAccount() -> Bool {
        do {
            let session = ODSession.default()
            let search = try ODNode(session: session, type: ODNodeType(kODNodeTypeAuthentication))
            let directories = try search.subnodeNames().compactMap { $0 as? String }
            let local = try ODNode(session: session, name: "/Local/Default")
            let attributes = [kODAttributeTypeUniqueID, kODAttributeTypeAuthenticationAuthority, kODAttributeTypePassword]
            let query = try ODQuery(
                node: local, forRecordTypes: kODRecordTypeUsers, attribute: nil, matchType: ODMatchType(kODMatchAny), queryValues: nil,
                returnAttributes: attributes, maximumResults: 0)
            var accounts: [Account] = []
            for case let record as ODRecord in try query.resultsAllowingPartial(false) {
                let details = try record.recordDetails(forAttributes: attributes)
                func values(_ name: String) -> [Any] { details[name] as? [Any] ?? [] }
                guard let text = values(kODAttributeTypeUniqueID).first as? String, let id = Int(text) else { return false }
                let passwords = values(kODAttributeTypePassword)
                accounts.append(Account(
                    id: id, hasAuthentication: !values(kODAttributeTypeAuthenticationAuthority).isEmpty,
                    password: passwords.count == 1 ? passwords[0] as? String : nil))
            }
            return isOnlyAccount(own: Int(getuid()), accounts: accounts, directories: directories)
        } catch {
            return false
        }
    }
}
#endif
