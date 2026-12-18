import XCTest

/// Taps through the app the way a rider would. Needs location granted at downtown Vancouver and the live API.
final class Flow: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRowSearchAndPin() {
        let app = XCUIApplication()
        app.launch()
        let title = app.staticTexts["stopTitle"]

        // Nearby row → Stop → back
        let row = app.buttons["line"].firstMatch
        XCTAssert(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssert(title.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssert(row.waitForExistence(timeout: 5))

        // Search → type → result → Stop
        app.buttons["search"].tap()
        let field = app.textFields["query"]
        XCTAssert(field.waitForExistence(timeout: 5))
        field.typeText("waterfront") // no tap: the field must already have the keyboard
        let result = app.buttons["result"].firstMatch
        XCTAssert(result.waitForExistence(timeout: 10))
        result.tap()
        XCTAssert(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Waterfront Station @ Bay 1"].exists || title.label.hasPrefix("Waterfront"))
        app.navigationBars.buttons.firstMatch.tap()

        // Map pin → Stop
        app.buttons["Clear"].tap()
        let pin = app.descendants(matching: .any).matching(identifier: "pin").firstMatch
        XCTAssert(pin.waitForExistence(timeout: 15))
        pin.tap()
        XCTAssert(title.waitForExistence(timeout: 5))
    }

    /// Phone: the map button opens the map with pins and no keyboard; back returns to Nearby.
    func testMapButton() {
        let app = XCUIApplication()
        app.launch()
        let map = app.buttons["map"]
        XCTAssert(map.waitForExistence(timeout: 15))
        map.tap()
        XCTAssert(app.descendants(matching: .any).matching(identifier: "pin").firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.buttons["Back"].tap()
        XCTAssert(map.waitForExistence(timeout: 5))
    }

    /// iPad: open a stop, then drag the full-screen window's resize corner to a narrow, compact-width window
    /// (real iPadOS windowing). The stop must stay open. Screenshot goes to $SHOTDIR (set TEST_RUNNER_SHOTDIR).
    func testResizeWindow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-stop", "30"]
        app.launch()
        XCTAssert(app.staticTexts["stopTitle"].waitForExistence(timeout: 10))
        let corner = app.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -6, dy: -6))
        corner.press(forDuration: 0.6, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.95)))
        sleep(3)
        XCTAssert(app.staticTexts["stopTitle"].exists, "the open stop survives resizing to compact")
        if let dir = ProcessInfo.processInfo.environment["SHOTDIR"] {
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/ipad-window-compact.png"))
        }
    }
}
