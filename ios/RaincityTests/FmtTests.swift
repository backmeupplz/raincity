import SwiftUI
import XCTest
@testable import Raincity

final class FmtTests: XCTestCase {
    func testMinutesUseServerClock() {
        XCTAssertEqual(Fmt.minutes(1_000_120, serverNow: 1_000_000), 2)
        XCTAssertEqual(Fmt.minutes(1_000_015, serverNow: 1_000_000), 0) // "Now"
        XCTAssertEqual(Fmt.minutes(999_985, serverNow: 1_000_000), 0)   // just leaving, still "Now"
        XCTAssertNil(Fmt.minutes(999_900, serverNow: 1_000_000))        // gone
    }

    func testNames() {
        XCTAssertEqual(Fmt.splitDirection("Northbound Burrard St @ Robson St").name, "Burrard St @ Robson St")
        XCTAssertEqual(Fmt.splitDirection("Waterfront Station").direction, nil)
        XCTAssertEqual(Fmt.near("Southbound Howe St @ W Georgia St"), "Near Howe St & W Georgia St")
        XCTAssertEqual(Fmt.headsign("Northbound To Lonsdale Quay"), "Lonsdale Quay")
        XCTAssertEqual(Fmt.headsign("Train To Mission"), "Mission")
        XCTAssertEqual(Fmt.headsign("Burrard Station"), "Burrard Station")
        XCTAssertEqual(Fmt.badge("Expo Line"), "Expo")
        XCTAssertEqual(Fmt.badge("Millennium Line"), "Millennium")
        XCTAssertEqual(Fmt.badge("WCE"), "WCE")
        XCTAssertEqual(Fmt.badge("SeaBus"), "SeaBus")
        XCTAssertEqual(Fmt.badge("99"), "99")
        XCTAssertEqual(Fmt.distance(144), "144 m")
        XCTAssertEqual(Fmt.distance(1450), "1.4 km")
    }

    func testDecodesSpecSample() throws {
        let json = """
        {"now":1797543483,"live":1797543467,"lines":[{"route":"2","long":"Macdonald","kind":"bus","color":"#2B3440","text":"#FFFFFF",
        "headsign":"Burrard Station","deps":[{"t":1797543593,"live":true,"delay":-60}],
        "stop":{"id":"30","code":"50030","name":"Northbound Burrard St @ Robson St","lat":49.283593,"lon":-123.12214,"kind":"bus","dist":144}}],
        "stops":[{"id":"4882","code":"54830","name":"Southbound Howe St @ W Georgia St","lat":49.282906,"lon":-123.119595,"kind":"bus","dist":83,"routes":["14","4","7"]}]}
        """
        let r = try JSONDecoder().decode(NearbyResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.lines[0].deps[0].live, true)
        XCTAssertEqual(r.stops[0].routes?.count, 3)
        let pins = try JSONDecoder().decode(PinsResponse.self, from: Data(#"{"version":"x","stops":[["1","A St",49.2,-123.1,"bus"]]}"#.utf8))
        XCTAssertEqual(pins.stops[0].name, "A St")
    }

    /// Times use tabular figures: "111" and "000" must be the same width in the bundled font.
    @MainActor func testTabularFigures() {
        func width(_ s: String) -> CGFloat {
            ImageRenderer(content: Text(s).font(.ah(28, .bold)).monospacedDigit()).uiImage?.size.width ?? 0
        }
        XCTAssertNotNil(UIFont(name: "AtkinsonHyperlegibleNext-Regular", size: 12), "font is bundled and registered")
        XCTAssertGreaterThan(width("000"), 0)
        XCTAssertEqual(width("111"), width("000"), accuracy: 0.5)
    }

    func testFeedbackMail() {
        let m = Feedback.mail(platform: "iPhone", version: "1.0.3", build: "4", os: "iOS 26.1", device: "iPhone17,1", language: "en-CA")
        XCTAssertEqual(m.subject, "Raincity Transit feedback (iPhone 1.0.3)")
        XCTAssertEqual(m.body, "\n\n--\nApp: Raincity Transit iPhone 1.0.3 (4)\nSystem: iOS 26.1\nDevice: iPhone17,1\nLanguage: en-CA\n")
        XCTAssertEqual(m.url, "mailto:support@borodutch.com?subject=Raincity%20Transit%20feedback%20%28iPhone%201.0.3%29"
            + "&body=%0D%0A%0D%0A--%0D%0AApp%3A%20Raincity%20Transit%20iPhone%201.0.3%20%284%29%0D%0ASystem%3A%20iOS%2026.1"
            + "%0D%0ADevice%3A%20iPhone17%2C1%0D%0ALanguage%3A%20en-CA%0D%0A")
        XCTAssertEqual(m.text, "To: support@borodutch.com\nSubject: Raincity Transit feedback (iPhone 1.0.3)\n\n"
            + "App: Raincity Transit iPhone 1.0.3 (4)\nSystem: iOS 26.1\nDevice: iPhone17,1\nLanguage: en-CA\n")
    }
}
