#if os(macOS)
@testable import HelperCore
import Testing

@Suite("Screen owner")
struct ScreenOwnerTests {
    private typealias Account = ScreenOwner.Account
    private let system = [-2, 0, 1, 248].map { Account(id: $0, hasAuthentication: false, password: "*") }
    private let owner = person(501)

    private static func person(_ id: Int) -> Account { Account(id: id, hasAuthentication: true, password: "********") }

    private func only(_ accounts: [Account], own: Int = 501, _ directories: [String] = ["/Local/Default"]) -> Bool {
        ScreenOwner.isOnlyAccount(own: own, accounts: accounts, directories: directories)
    }

    @Test func accountsNobodyCanLogInToDoNotCount() { #expect(only(system + [owner])) }
    @Test func aSecondPersonMeansNoVideo() { #expect(!only(system + [owner, Self.person(502)])) }
    @Test func aHiddenAdministratorMeansNoVideo() { #expect(!only(system + [owner, Self.person(401)])) }
    @Test func rootWithAPasswordMeansNoVideo() { #expect(!only([Self.person(0), owner])) }
    /// Another account under the same number is still another login.
    @Test func aTwinOfTheOwnerMeansNoVideo() { #expect(!only([owner, owner])) }

    @Test(arguments: [nil, "", "x7Gh", "**"]) func anUnclearPasswordMeansNoVideo(password: String?) {
        #expect(!only([owner, Account(id: 300, hasAuthentication: false, password: password)]))
    }

    @Test func aNetworkDirectoryMeansNoVideo() {
        #expect(!only([owner], ["/Local/Default", "/LDAPv3/example"]) && !only([owner], []))
    }

    @Test func missingOrSystemOwnerMeansNoVideo() {
        #expect(!only([]) && !only([Self.person(502)]) && !only([Self.person(0)], own: 0))
    }
}
#endif
