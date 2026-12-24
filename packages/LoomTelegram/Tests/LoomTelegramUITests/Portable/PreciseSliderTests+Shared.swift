import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PreciseSliderTests: WindowTestCase {
    func makeView(_ source: String, width: CGFloat = 401, height: CGFloat = 300) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(x: 0, y: 0, width: width, height: height))
        mountWindow(view, titled: true)
        view.updateNow()
        return view
    }

    func row(_ args: String) throws -> (LoomView, [(String, [Value])]) {
        try (makeView("Screen { Card { PreciseSliderRow(\(args)) } }"), [])
    }

    func testRowHeightsFollowLegacy() throws {
        for (args, height) in [("value: 0.5, id: \"p\"", 40.0), ("value: 0.5, id: \"p\", markers: [\"1\", \"9\"]", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\"", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\", editable: true", 68.0)] as [(String, CGFloat)] {
            let (view, _) = try row(args)
            let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
            var box: Element? = slider.parent
            while let b = box, b.kind != .zstack { box = b.parent }
            XCTAssertEqual(box?.frame.height, height, args)
            XCTAssertEqual(view.rect(of: slider).maxY - (box.map { view.rect(of: $0).minY } ?? 0), height == 40 ? 30 : height - 10, args)
        }
    }
}
