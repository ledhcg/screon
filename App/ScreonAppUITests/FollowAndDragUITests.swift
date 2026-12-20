import XCTest

/// End-to-end checks for the device defaults, drag lock, Hold, edge auto-scroll, keyboard avoidance and tap-then-drag, against the mock
/// RFB server. Like `InputUITests`, the tests only act (plus a few UI assertions); what reached the server is checked by
/// `Tools/mock-rfb-server/verify_follow.py`, which reads one connection per test, **in the order of the test names** (XCTest runs them
/// alphabetically, hence the numbers).
///
/// Run via: Tools/mock-rfb-server/run_device_test.sh (real iPhone/iPad) or with the simulator and `TestServer.host` left at 127.0.0.1.
final class FollowAndDragUITests: XCTestCase {
    /// Screen size of the fake server.
    private let remote = CGSize(width: 800, height: 600)

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ environment: [String: String]) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        // A fresh settings suite each time: persisted choices (touch style, sidebar) from an earlier run must not leak in.
        app.launchEnvironment = [
            "RFB_HOST": TestServer.host, "RFB_PORT": "5959", "RFB_DEFAULTS_SUITE": "follow-\(UUID().uuidString)",
        ].merging(environment) { _, new in new }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let screen = app.descendants(matching: .any).matching(identifier: "screon").firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 30), "remote screen view not found:\n\(app.debugDescription)")
        Thread.sleep(forTimeInterval: 4) // connection, first frame, layout
        return (app, screen)
    }

    /// The fixed environment of the coordinate tests: direct touch, no sidebar, full toolbar.
    private let direct = ["RFB_TOUCH_MODE": "direct", "RFB_SIDEBAR": "hidden", "RFB_TOOLBAR_COLLAPSED": "0"]

    /// A Mac pixel of the fake screen → a coordinate in the view, for the unzoomed fit placement.
    private func point(_ screen: XCUIElement, _ x: Double, _ y: Double) -> XCUICoordinate {
        let frame = screen.frame
        let scale = min(frame.width / remote.width, frame.height / remote.height)
        let origin = CGPoint(x: (frame.width - remote.width * scale) / 2, y: (frame.height - remote.height * scale) / 2)
        return screen.coordinate(withNormalizedOffset: CGVector(
            dx: (origin.x + x * scale) / frame.width, dy: (origin.y + y * scale) / frame.height
        ))
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Connection 1: with no overrides, the device's own defaults. iPad: sidebar and full toolbar, direct touch (a tap clicks where it lands).
    /// iPhone: collapsed toolbar, no sidebar.
    func test1DeviceDefaults() throws {
        let (app, screen) = launch([:])
        shot(app, "1-defaults")
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(app.buttons["Undo"].exists, "iPad: the sidebar is shown by default")
            XCTAssertTrue(app.buttons["Drag lock"].exists, "iPad: the toolbar starts expanded")
            point(screen, 100, 100).tap() // direct touch: verify_follow.py expects a click at (100, 100)
        } else {
            XCTAssertTrue(app.buttons["Show toolbar"].exists, "iPhone: the toolbar starts collapsed")
            XCTAssertFalse(app.buttons["Undo"].exists, "iPhone: no sidebar")
        }
        Thread.sleep(forTimeInterval: 1)
    }

    /// Connection 2: drag lock carries the button across a swipe and a tap drops; Hold keeps ← down until tapped again.
    func test2DragLockAndHold() throws {
        let (app, screen) = launch(direct)
        point(screen, 100, 100).tap()
        Thread.sleep(forTimeInterval: 0.8)

        let lock = app.buttons["Drag lock"]
        lock.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(lock.isSelected, "drag lock shows as on")
        point(screen, 100, 100).press(forDuration: 0.05, thenDragTo: point(screen, 400, 300))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(lock.isSelected, "lifting the finger keeps the lock")
        point(screen, 500, 400).tap() // drop
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(lock.isSelected, "the tap dropped and released the lock")

        app.buttons["Extra keys"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        let hold = app.buttons["Hold key"]
        hold.tap()
        app.buttons["Left arrow"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(hold.value as? String, "Holding ←")
        shot(app, "2-holding")
        hold.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(hold.value as? String ?? "", "")
    }

    /// Connection 3: zoomed in, press-and-hold drag to the right edge and keep the finger still: the Mac screen scrolls by itself and the
    /// dragged pointer keeps going right, well past what was visible.
    func test3EdgeAutoScroll() throws {
        let (app, screen) = launch(direct)
        screen.pinch(withScale: 3, velocity: 1)
        Thread.sleep(forTimeInterval: 1)
        shot(app, "3-zoomed")
        let start = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let edge = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.985, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: edge, withVelocity: .default, thenHoldForDuration: 2.5)
        Thread.sleep(forTimeInterval: 0.8)
        shot(app, "3-after-edge-scroll")
    }

    /// Connection 4: the pointer near the bottom of the Mac screen stays visible above the on-screen keyboard (checked on the screenshots:
    /// the server draws a marker at the pointer), and typing still works.
    func test4KeyboardAvoidance() throws {
        let (app, screen) = launch(direct)
        point(screen, 400, 560).tap()
        Thread.sleep(forTimeInterval: 1)
        shot(app, "4-before-keyboard")
        app.buttons["Keyboard"].tap()
        Thread.sleep(forTimeInterval: 2)
        let keyboard = app.keyboards.firstMatch
        shot(app, "4-keyboard-up")
        if keyboard.exists {
            // The Mac screen did not shrink: the accessibility value still reports the full fitted size.
            print("RS_KEYBOARD_TOP \(keyboard.frame.minY) SCREEN \(screen.frame)")
        }
        app.typeText("x")
        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["Keyboard"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, "4-keyboard-down")
    }

    /// Connection 5, trackpad mode with a widened window (XCUITest is slower than a finger): a lone tap still clicks, tap-then-drag is one
    /// press-drag-release with no click before it, and a double tap stays a double click.
    func test5TapThenDrag() throws {
        let (app, screen) = launch(["RFB_TOUCH_MODE": "trackpad", "RFB_SIDEBAR": "hidden", "RFB_TOOLBAR_COLLAPSED": "0",
                                    "RFB_TAP_DRAG_WINDOW": "2.5"])
        let middle = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let right = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        let down = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        middle.press(forDuration: 0.05, thenDragTo: right) // place the pointer
        Thread.sleep(forTimeInterval: 1)

        middle.tap() // a lone tap: clicks once the window runs out
        Thread.sleep(forTimeInterval: 3.5)

        middle.tap()
        middle.press(forDuration: 0.05, thenDragTo: down) // tap, then drag
        Thread.sleep(forTimeInterval: 1.5)
        shot(app, "5-after-tap-drag")

        middle.doubleTap()
        Thread.sleep(forTimeInterval: 3.5)
    }
}
