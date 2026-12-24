import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MediaDustTests: WindowTestCase {
    override func setUp() {
        super.setUp()
        LoomFrameClock.assumeVisible = true
        addTeardownBlock { LoomFrameClock.assumeVisible = false }
    }

    func render(_ source: String, state: [String: Value] = [:], titled: Bool = true, trust: LoomTrust = .app) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: .light, initialState: state, frame: CGRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        mountWindow(view, titled: titled)
        view.updateNow()
        return view
    }

    func testRoundCentredZStackRoundsAndPlainPixelCentreKeepsFlooring() throws {
        let view = try render("""
        VStack(alignment: .leading, spacing: 0) {
            ZStack { Rect().frame(width: 101, height: 31).id("r") }.pixelCenter("round").frame(width: 240, height: 160)
            ZStack { Rect().frame(width: 101, height: 31).id("f") }.pixelCenter().frame(width: 240, height: 160)
        }
        """)
        let r = try XCTUnwrap(view.element(id: "r"))
        let f = try XCTUnwrap(view.element(id: "f"))
        XCTAssertEqual(r.frame.origin, CGPoint(x: 70, y: 65))
        XCTAssertEqual(f.frame.origin, CGPoint(x: 69, y: 64), "pixelCenter() alone leaves a ZStack flooring to whole points")
    }
}
