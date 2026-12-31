#if os(macOS)
@testable import HelperCore
import Testing

@Suite("Screen Sharing server")
struct ScreenSharingServerTests {
    private let path = ScreenSharingServer.path

    @Test func theSystemsOwnServerIsTrusted() { #expect(ScreenSharingServer.isGenuine(path: path, user: 0, parent: 1)) }

    @Test(arguments: ["/tmp/screensharingd", "/Users/alice" + ScreenSharingServer.path, ScreenSharingServer.path + "/x", ""])
    func aProgramFromElsewhereIsNot(path: String) { #expect(!ScreenSharingServer.isGenuine(path: path, user: 0, parent: 1)) }

    /// A person may start the system's file themselves: then it is not the service.
    @Test func theSameFileStartedByAPersonIsNot() {
        #expect(!ScreenSharingServer.isGenuine(path: path, user: 501, parent: 1) && !ScreenSharingServer.isGenuine(path: path, user: 0, parent: 400))
    }
}
#endif
