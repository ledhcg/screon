import XCTest

/// The air pointer end to end, with made-up motion (`RFB_FAKE_MOTION`: the phone turns steadily to the right). What reached the server is
/// checked by `Tools/mock-rfb-server/verify_air.py`. Run with `run_air_test.sh`, on an iPhone simulator.
final class AirPointerUITests: XCTestCase {
    func testAimClickAndDrag() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "RFB_HOST": TestServer.host, "RFB_PORT": "5979", "RFB_DEFAULTS_SUITE": "air-\(UUID().uuidString)", "RFB_DEVICE": "phone",
            "RFB_TOUCH_MODE": "air", "RFB_FAKE_MOTION": "1", "RFB_TAP_DRAG_WINDOW": "2",
        ]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let screen = app.descendants(matching: .any).matching(identifier: "screon").firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 4) // connection, first frame, layout; nobody touches the screen, so nothing may move
        let thumb = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.75))
        thumb.press(forDuration: 0.7) // 1. aim
        Thread.sleep(forTimeInterval: 1)
        thumb.tap() // 2. click at the pointer
        Thread.sleep(forTimeInterval: 3) // longer than the tap-then-drag window
        thumb.tap() // 3. tap, then rest: drag
        thumb.press(forDuration: 0.7)
        Thread.sleep(forTimeInterval: 1)
    }
}
