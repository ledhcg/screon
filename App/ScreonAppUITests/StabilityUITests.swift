import XCTest

/// The Mac hangs while somebody is controlling it: the connection stays open and nothing answers. The app has to notice and reconnect by itself, and input
/// has to arrive again. `Tools/mock-rfb-server/verify_stability.py` reads the times from the server's log.
final class StabilityUITests: XCTestCase {
    func testControlComesBackByItself() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "RFB_HOST": TestServer.host, "RFB_PORT": "5989", "RFB_TOUCH_MODE": "direct",
            "RFB_DEFAULTS_SUITE": "stability-ui-test-\(UUID().uuidString)",
        ]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let screen = app.descendants(matching: .any).matching(identifier: "screon").firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 30), "could not enter the session")
        Thread.sleep(forTimeInterval: 2)

        let point = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        let end = Date().addingTimeInterval(45)
        while Date() < end {
            point.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(screen.exists, "the session must still be on screen")
    }
}
