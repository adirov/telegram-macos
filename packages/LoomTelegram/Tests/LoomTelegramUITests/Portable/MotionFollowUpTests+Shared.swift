import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MotionFollowUpTests: XCTestCase {
    override func tearDown() {
        LoomStandardLibrary.reduceMotionOverride = nil
        super.tearDown()
    }

    func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        view.updateNow()
        return view
    }

    func testReduceMotionSource() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        let view = try makeView("""
        import motion
        state reduce = false from motion.reduced()
        ZStack { Text(reduce ? "fade" : "push").id("t") }
        """)
        XCTAssertEqual(view.runtime.value(of: "reduce"), .bool(true))
    }
}
