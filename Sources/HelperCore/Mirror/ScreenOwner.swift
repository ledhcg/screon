#if os(macOS)
import Foundation
import OpenDirectory

/// Whether a login to this Mac can only have been made by the person whose screen Screon would show.
///
/// The relay sees that a login was accepted, not whose it was: the name is encrypted for the Mac. Screen Sharing would give another account its
/// own desktop, while the video always shows the desktop Screon runs on. So there is video only where no other account exists.
public enum ScreenOwner {
    /// Accounts of people begin here; below are those of the system.
    private static let firstPerson = 500

    static func isOnlyAccount(own: Int, localUserIDs: [Int], directories: [String]) -> Bool {
        own >= firstPerson && directories.allSatisfy { $0.hasPrefix("/Local/") } && Set(localUserIDs.filter { $0 >= firstPerson }) == [own]
    }

    /// False also when the accounts cannot be read.
    public static func isOnlyAccount() -> Bool {
        do {
            let session = ODSession.default()
            let search = try ODNode(session: session, type: ODNodeType(kODNodeTypeAuthentication))
            let directories = try search.subnodeNames().compactMap { $0 as? String }
            let local = try ODNode(session: session, name: "/Local/Default")
            let query = try ODQuery(
                node: local, forRecordTypes: kODRecordTypeUsers, attribute: nil, matchType: ODMatchType(kODMatchAny), queryValues: nil,
                returnAttributes: kODAttributeTypeUniqueID, maximumResults: 0)
            var ids: [Int] = []
            for case let record as ODRecord in try query.resultsAllowingPartial(false) {
                guard let text = try record.values(forAttribute: kODAttributeTypeUniqueID).first as? String, let id = Int(text) else { return false }
                ids.append(id)
            }
            return !directories.isEmpty && isOnlyAccount(own: Int(getuid()), localUserIDs: ids, directories: directories)
        } catch {
            return false
        }
    }
}
#endif
