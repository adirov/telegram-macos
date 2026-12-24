import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LinearProgressTests: WindowTestCase {
    func testOptionsParseTheLegacySettings() {
        let o = LoomLinearOptions(.record(["align": .string("center"), "round": .bool(true), "radius": .int(0), "minimum": .bool(true), "fetching": .double(0.5), "ranges": .list([.list([.double(0.1), .double(0.4)]), .list([.double(0.9), .double(0.2)])]), "preview": .double(0.7), "scrubber": .string("x"), "live": .bool(false)]))
        XCTAssertEqual(o.align, .center)
        XCTAssertTrue(o.round)
        XCTAssertEqual(o.radius, 0)
        XCTAssertTrue(o.minimum)
        XCTAssertEqual(o.ranges, [0.1 ..< 0.4])
        XCTAssertEqual(o.preview, 0.7)
        XCTAssertFalse(o.live)
        XCTAssertEqual(LoomLinearOptions.playback(.record(["duration": .double(10), "offset": .double(4), "speed": .double(1.5), "seek": .int(3)])), LoomLinearOptions.Playback(duration: 10, begin: nil, offset: 4, speed: 1.5, seek: 3))
        XCTAssertNil(LoomLinearOptions.playback(.null))
        XCTAssertEqual(LoomLinearOptions(.null).align, .bottom)
        XCTAssertTrue(LoomLinearOptions(.null).live)
    }
}
