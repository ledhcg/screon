import XCTest

/// Console Mode end-to-end against the mock RFB server. Performs actions and checks on-screen controls;
/// `Tools/mock-rfb-server/verify_console.py` reads the server log to verify exact key/mouse press and release pairs with no stuck input.
final class ConsoleUITests: XCTestCase {
    func testConsoleButtonsStickPresetsAndCleanExit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = [
            "RFB_HOST": TestServer.host,
            "RFB_PORT": "5959",
            "RFB_TOUCH_MODE": "direct",
            "RFB_TOOLBAR_COLLAPSED": "0",
            "RFB_SIDEBAR": "leading",
            "RFB_IGNORE_PHYSICAL_CONTROLLER": "1",
            "RFB_DEFAULTS_SUITE": "console-ui-test-\(UUID().uuidString)",
        ]
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let screen = app.descendants(matching: .any).matching(identifier: "screon").firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 30), "could not enter the session:\n\(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)

        // A click on the Mac screen first: the console has to go on from there, and the look pad has to move the pointer away from it.
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).tap()
        Thread.sleep(forTimeInterval: 1)

        // Open Console Mode from the sidebar (or toolbar on narrow screens).
        let sidebarConsole = app.buttons["sidebar-console-button"]
        let toolbarConsole = app.buttons["toolbar-console-button"]
        if sidebarConsole.waitForExistence(timeout: 5) {
            sidebarConsole.tap()
        } else {
            XCTAssertTrue(toolbarConsole.waitForExistence(timeout: 5), "console mode button did not appear")
            toolbarConsole.tap()
        }

        let buttonA = app.buttons["console-button-a"]
        let buttonB = app.buttons["console-button-b"]
        let buttonR2 = app.buttons["console-button-r2"]
        let buttonMenu = app.buttons["console-button-menu"]
        let leftStick = app.otherElements["console-stick-left"]
        XCTAssertTrue(buttonA.waitForExistence(timeout: 5), "console face button A did not appear:\n\(app.debugDescription)")
        XCTAssertTrue(buttonB.exists)
        XCTAssertTrue(buttonR2.exists)
        XCTAssertTrue(buttonMenu.exists)
        XCTAssertTrue(leftStick.exists)
        Thread.sleep(forTimeInterval: 0.5)

        // 1. Tap A -> Space down/up.
        buttonA.tap()
        Thread.sleep(forTimeInterval: 0.3)

        // 2. Hold B for 0.35s -> 'c' down/up with no auto-repeat.
        buttonB.press(forDuration: 0.35)
        Thread.sleep(forTimeInterval: 0.3)

        // 3. Drag the look pad -> the pointer moves. Tap R2 -> left mouse button down/up right there.
        let lookPad = app.otherElements["console-look-pad"]
        XCTAssertTrue(lookPad.exists)
        lookPad.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: lookPad.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.8)))
        Thread.sleep(forTimeInterval: 0.3)
        buttonR2.tap()
        Thread.sleep(forTimeInterval: 0.3)

        // 4. Drag Left Stick up-right -> diagonal W + D down/up.
        let stickCenter = leftStick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let stickUpRight = leftStick.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.05))
        stickCenter.press(forDuration: 0.15, thenDragTo: stickUpRight)
        Thread.sleep(forTimeInterval: 0.3)

        // 5. Tap Menu -> Escape down/up.
        buttonMenu.tap()
        Thread.sleep(forTimeInterval: 0.3)

        // 6. Open Console settings, switch preset to Arrow keys, close settings, tap B -> 'x'.
        let settingsButton = app.buttons["console-settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        let presetRow = app.buttons.matching(NSPredicate(format: "label == 'Preset' AND value == 'WASD + Mouse'")).firstMatch
        XCTAssertTrue(presetRow.waitForExistence(timeout: 5), "Preset row did not appear:\n\(app.debugDescription)")
        presetRow.tap()
        let arrowOption = app.buttons["Arrow keys"]
        XCTAssertTrue(arrowOption.waitForExistence(timeout: 5), "Arrow keys option did not appear")
        arrowOption.tap()
        let closeButton = app.buttons["Close"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        closeButton.tap()
        Thread.sleep(forTimeInterval: 0.4)

        XCTAssertTrue(buttonB.waitForExistence(timeout: 5))
        buttonB.tap()
        Thread.sleep(forTimeInterval: 0.3)

        // 7. Exit Console Mode cleanly.
        let exitButton = app.buttons["console-exit-button"]
        XCTAssertTrue(exitButton.waitForExistence(timeout: 5))
        exitButton.tap()
        XCTAssertTrue(buttonA.waitForNonExistence(timeout: 5), "console controls must disappear after exiting")
        Thread.sleep(forTimeInterval: 0.5)
    }
}
