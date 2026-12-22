import XCTest

extension XCUIApplication {
    func element(_ identifier: String) -> XCUIElement { descendants(matching: .any).matching(identifier: identifier).firstMatch }

    /// The computer list is on screen.
    func waitForList(timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(buttons["add-computer"].waitForExistence(timeout: timeout), "list not shown:\n\(debugDescription)", file: file, line: line)
    }

    /// Opens "Add a computer" and returns its address field, focused.
    @discardableResult
    func openAddress(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        buttons["add-computer"].tap()
        let field = textFields["address-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no address field:\n\(debugDescription)", file: file, line: line)
        field.tap()
        return field
    }

    /// Opens the actions of a saved computer: its "More" menu on a phone, its page on a wide screen.
    func openActions(of name: String) {
        if element("more.\(name)").exists { element("more.\(name)").tap() } else { element("computer.\(name)").tap() }
    }

    /// A wide screen shows the actions of one computer at a time, on its page.
    func showPage(of name: String) {
        let row = element("computer.\(name)")
        if row.waitForExistence(timeout: 10), !element("screen.\(name)").exists { row.tap() }
    }

    /// Closes a sheet with its close button.
    func dismissSheet() {
        let close = buttons["sheet-close"].firstMatch
        if close.exists { close.tap() }
        _ = close.waitForNonExistence(timeout: 3)
    }

    /// A button by its label.
    func labelled(_ label: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// Which part of the session options a row is in.
    private static let parts = [
        "Display": "Picture", "Picture quality": "Picture", "Pointer style": "Picture", "Sync": "Clipboard", "Pinch and rotate": "Gestures",
        "Pencil double tap": "Gestures",
    ]

    /// Opens the options (`opener` nil: they are open) at the part that has `row`.
    func openOption(_ row: String, opener: String? = "Options") {
        if let opener { buttons[opener].firstMatch.tap() }
        _ = buttons["sheet-close"].waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 0.6)
        // The sidebar has a key called Control, too: the one in the sheet is the last.
        let name = Self.parts[row] ?? "Control"
        buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.last?.tap()
    }

    /// Sets the row `row` of the session options to `option`, and closes them.
    func setOption(_ option: String, inRow row: String, opener: String? = "Options", file: StaticString = #filePath, line: UInt = #line) {
        openOption(row, opener: opener)
        let rowButton = labelled(row)
        XCTAssertTrue(rowButton.waitForExistence(timeout: 5), "no row '\(row)' in the sheet. Tree:\n\(debugDescription)", file: file, line: line)
        rowButton.tap()
        let choice = labelled(option)
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "no option '\(option)'. Tree:\n\(debugDescription)", file: file, line: line)
        choice.tap()
        dismissSheet()
    }
}
