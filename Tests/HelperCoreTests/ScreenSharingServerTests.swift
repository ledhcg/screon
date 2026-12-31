#if os(macOS)
import Darwin
@testable import HelperCore
import Testing

@Suite("Screen Sharing server")
struct ScreenSharingServerTests {
    private let path = ScreenSharingServer.path

    @Test func theSystemsOwnServerIsTrusted() { #expect(ScreenSharingServer.isGenuine(path: path, user: 0, parent: 1)) }

    @Test(arguments: ["/tmp/screensharingd", "/Users/alice" + ScreenSharingServer.path, ScreenSharingServer.path + "/x", ""])
    func aProgramFromElsewhereIsNot(path: String) { #expect(!ScreenSharingServer.isGenuine(path: path, user: 0, parent: 1)) }

    /// The imitation closes its listener once the viewer is connected: the connection itself still gives it away.
    @Test func aProgramOfThisPersonOnThePortIsFoundListeningAndConnected() throws {
        func held(_ port: UInt16) -> Bool { ScreenSharingServer.isHeldByThisPerson(port: port, among: [getpid()]) }
        let listener = socket(AF_INET, SOCK_STREAM, 0), viewer = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in(), length = socklen_t(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        try withUnsafeMutablePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try #require(bind(listener, $0, length) == 0 && listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0)
                try #require(connect(viewer, $0, length) == 0)
            }
        }
        let port = UInt16(bigEndian: address.sin_port), server = accept(listener, nil, nil)
        #expect(held(port))
        close(listener)
        #expect(server >= 0 && held(port))
        close(server)
        #expect(!held(port), "the viewer's own end is on another port")
        close(viewer)
    }

    /// A person may start the system's file themselves: then it is not the service.
    @Test func theSameFileStartedByAPersonIsNot() {
        #expect(!ScreenSharingServer.isGenuine(path: path, user: 501, parent: 1) && !ScreenSharingServer.isGenuine(path: path, user: 0, parent: 400))
    }
}
#endif
