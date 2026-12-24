import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class StrokeKeyframesTests: WindowTestCase {
    func testTheModelParsesStrokeTracksAndPerTrackCurves() throws {
        let k = try XCTUnwrap(LoomKeyframes.parse(.record([
            "strokeStart": .list([.int(0), .int(1)]), "strokeStartCurve": .string("easeIn"),
            "strokeEnd": .list([.int(0), .int(1)]), "strokeEndCurve": .string("easeOut"),
            "dashPhase": .list([.int(0), .int(8)]), "duration": .double(1.25), "repeat": .bool(true),
        ])))
        XCTAssertEqual(k.values["strokeStart"], [0, 1])
        XCTAssertEqual(k.values["strokeEnd"], [0, 1])
        XCTAssertEqual(k.values["lineDashPhase"], [0, 8])
        XCTAssertEqual(k.trackCurves["strokeStart"], .named("easeIn"))
        XCTAssertEqual(k.trackCurves["strokeEnd"], .named("easeOut"))
        XCTAssertNil(k.trackCurves["lineDashPhase"])
        XCTAssertEqual(k.repeatCount, .infinity)
    }
}
