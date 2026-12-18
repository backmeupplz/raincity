import XCTest

/// Rotates the simulator for screenshots (sim.sh ORIENT=landscape): there is no simctl command for it.
final class Rotate: XCTestCase {
    func testLandscape() { XCUIDevice.shared.orientation = .landscapeLeft }
    func testPortrait() { XCUIDevice.shared.orientation = .portrait }
}
