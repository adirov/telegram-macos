import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class FireTimerTests: XCTestCase {
    var windows: [TestWindow] = []

    func testPaintStepsFollowTheHeadSpeed() throws {
        let g = FireTimerGeometry.make(CGSize(width: 45, height: 45), lineWidth: 2)
        func schedule(remaining: Double, timeout: Double) -> FireTimerPaintSchedule {
            FireTimerPaintSchedule(geometry: g, lineWidth: 2, scale: 2, remaining: remaining, timeout: timeout, wall: 0, colorCount: 1, perSecondStep: 0)
        }
        XCTAssertEqual(try XCTUnwrap(schedule(remaining: 15, timeout: 30).delay(at: 0)), 0.5 / (2 * .pi * Double(g.radius) * 2 / 30), accuracy: 0.0001)
        XCTAssertGreaterThan(try XCTUnwrap(schedule(remaining: 86400, timeout: 86400 * 7).delay(at: 0)), 60, "a week-long ring wakes up rarely")
        XCTAssertNil(schedule(remaining: 15, timeout: 30).delay(at: 15))
    }
}
