import XCTest

/// iPhone Duo: folds and unfolds for real while the app runs, and checks that the open stop, the search text, the
/// map position and the Nearby scroll survive. Needs the "iPhone Duo" simulator, folded, and the hinge bridge from
/// github.com/tosbaha/duo-fold-control (`tools/duo-hinge-server.py`, port 8765) on the Mac; skipped without them.
/// Run: ios/fold-test.sh (see its header).
final class Fold: XCTestCase {
    let app = XCUIApplication()

    func hinge(_ state: String, line: UInt = #line) {
        let udid = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "booted"
        let url = URL(string: "http://127.0.0.1:8765/hinge?state=\(state)&udid=\(udid)")!
        var ok = false
        let done = expectation(description: "hinge")
        URLSession.shared.dataTask(with: url) { _, r, _ in ok = (r as? HTTPURLResponse)?.statusCode == 200; done.fulfill() }.resume()
        wait(for: [done], timeout: 20)
        XCTAssert(ok, "duo-hinge \(state) failed", line: line)
        sleep(3) // the move between displays is animated
        // A hinge change that did nothing would pass everything below, so check the window really changed.
        let w = app.windows.firstMatch.frame.width
        XCTAssert(state == "closed" ? w < 600 : w > 800, "window is \(w) pt wide after \(state)", line: line)
    }

    /// Offset of the station pin nearest the map's centre from that centre: a station (no "@" in its name) because
    /// stations are never thinned out, so the same one is there on both displays.
    func station(in map: CGRect, named: String? = nil) throws -> (name: String, offset: CGVector) {
        let c = CGPoint(x: map.midX, y: map.midY)
        var best: (String, CGVector)?
        func walk(_ s: XCUIElementSnapshot) {
            if s.identifier == "pin", !s.label.contains("@"), map.contains(s.frame.center), named == nil || s.label == named {
                let o = CGVector(dx: s.frame.midX - c.x, dy: s.frame.midY - c.y)
                if best.map({ hypot($0.1.dx, $0.1.dy) > hypot(o.dx, o.dy) }) ?? true { best = (s.label, o) }
            }
            s.children.forEach(walk)
        }
        walk(try app.snapshot())
        return try XCTUnwrap(best.map { (name: $0.0, offset: $0.1) }, "no station pin on the map")
    }

    func testFoldKeepsStopSearchAndMap() throws {
        continueAfterFailure = false
        let ping = expectation(description: "ping")
        var bridge = false
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8765/ping")!) { _, r, _ in bridge = r != nil; ping.fulfill() }.resume()
        wait(for: [ping], timeout: 5)
        try XCTSkipUnless(bridge, "duo-hinge-server isn't running")
        app.launch()
        try XCTSkipUnless(app.windows.firstMatch.frame.width < 600, "not a folded iPhone Duo")

        // Search text and a stop opened from its results.
        let search = app.buttons["search"]
        XCTAssert(search.waitForExistence(timeout: 15))
        search.tap()
        let field = app.textFields["query"]
        XCTAssert(field.waitForExistence(timeout: 5))
        field.typeText("waterfront")
        let result = app.buttons["result"].firstMatch
        XCTAssert(result.waitForExistence(timeout: 10))
        result.tap()
        let title = app.staticTexts["stopTitle"]
        XCTAssert(title.waitForExistence(timeout: 5))
        let stop = title.label
        hinge("flat")
        XCTAssertEqual(title.label, stop, "the open stop was lost unfolding")
        hinge("closed")
        XCTAssertEqual(title.label, stop, "the open stop was lost folding")
        app.buttons["BackButton"].tap() // on the Duo the bar's buttons stand in a column beside the status pill
        XCTAssert(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "waterfront", "the search text was lost")
        XCTAssert(result.waitForExistence(timeout: 10), "the results were lost")

        // The map, panned away from where it opens: the same station stays at the same spot from its centre.
        app.buttons["Clear"].tap()
        let map = app.maps.firstMatch
        XCTAssert(map.waitForExistence(timeout: 5))
        sleep(3)
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.35)))
        sleep(3)
        let before = try station(in: map.frame)
        for state in ["flat", "closed"] {
            hinge(state)
            let now = try station(in: map.frame, named: before.name)
            XCTAssertEqual(now.offset.dx, before.offset.dx, accuracy: 25, "map moved after \(state): \(before) → \(now)")
            XCTAssertEqual(now.offset.dy, before.offset.dy, accuracy: 25, "map moved after \(state): \(before) → \(now)")
        }
        XCTAssertNotEqual(field.value as? String, "waterfront", "the cleared search came back")

        // Nearby scrolled down: the same row stays first in view.
        app.buttons["Back"].tap()
        let rows = app.buttons.matching(identifier: "line")
        XCTAssert(rows.firstMatch.waitForExistence(timeout: 10))
        /// Route and headsign of the first row below the header (the list only holds the rows near the screen,
        /// and the times in the label tick).
        func firstInView() -> String {
            let top = search.frame.maxY + 30
            let row = (0..<rows.count).map { rows.element(boundBy: $0) }.first { $0.frame.midY > top }
            return row?.label.split(separator: ",").prefix(2).joined(separator: ",") ?? ""
        }
        let unscrolled = firstInView()
        rows.element(boundBy: 2).swipeUp()
        sleep(2)
        let first = firstInView()
        XCTAssertNotEqual(first, unscrolled, "the list didn't scroll")
        for state in ["flat", "closed"] {
            hinge(state)
            XCTAssertEqual(firstInView(), first, "the list scrolled back after \(state)")
        }
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
