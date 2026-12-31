#if os(macOS)
@testable import HelperCore
import Testing

@Suite("Screen owner")
struct ScreenOwnerTests {
    private func only(_ ids: [Int], own: Int = 501, _ directories: [String] = ["/Local/Default"]) -> Bool {
        ScreenOwner.isOnlyAccount(own: own, localUserIDs: ids, directories: directories)
    }

    @Test func systemAccountsDoNotCount() { #expect(only([-2, 0, 1, 201, 248, 501])) }
    @Test func aSecondPersonMeansNoVideo() { #expect(!only([0, 501, 502])) }
    @Test func aNetworkDirectoryMeansNoVideo() { #expect(!only([0, 501], ["/Local/Default", "/LDAPv3/example"])) }
    @Test func missingOrSystemOwnerMeansNoVideo() { #expect(!only([]) && !only([502]) && !only([0], own: 0)) }
}
#endif
