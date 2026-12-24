import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GlassTests: WindowTestCase {
    func testGlassModifierCompilesToBackdropRecord() throws {
        let view = try makeButtonTestView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 20, tintAlpha: 0.4).id(\"g\") }", windows: &windows, size: CGSize(width: 300, height: 200))
        let e = try XCTUnwrap(view.element(id: "g"))
        XCTAssertEqual(LoomSurfaceValues.field(e.style.backdrop, "material")?.text, "glass")
        XCTAssertEqual(LoomSurfaceValues.number(e.style.backdrop, "radius", default: 0), 20)
        XCTAssertEqual(LoomSurfaceValues.number(e.style.backdrop, "tintAlpha", default: 0), 0.4, accuracy: 0.0001)
    }
}
