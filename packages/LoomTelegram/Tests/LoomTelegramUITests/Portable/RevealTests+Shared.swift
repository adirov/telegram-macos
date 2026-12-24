import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
@testable import LoomTelegram

final class RevealTests: WindowTestCase {
    func makeView(_ source: String, height: CGFloat = 300, native: Bool = false) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(x: 0, y: 0, width: 400, height: height))
        view.hostedViewsFollowScroll = native
        return mountTestView(view, windows: &windows, offscreen: .orderedFront)
    }

    func cards(_ count: Int = 40) -> String {
        var rows = ""
        for i in 0..<count {
            if i > 0 { rows += "RowSeparator()\n" }
            switch i % 3 {
            case 0: rows += "Row(id: \"r\(i)\") { RowTitle(text: \"Row \(i)\"); Spacer() }\n"
            case 1: rows += "SwitchRow(title: \"Row \(i)\", on: true, id: \"r\(i)\")\n"
            default: rows += "SelectorRow(title: \"Row \(i)\", value: \"v\", id: \"r\(i)\")\n"
            }
        }
        return "Screen { SectionGap(); Card { \(rows) } }"
    }

    func testCentreMathsMatchesTableView() {
        let g = LoomRevealGeometry(viewport: 600, insetTop: 0, insetBottom: 0, contentHeight: 2000, scale: 2)
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 40), 720)
        XCTAssertEqual(g.centeredOffset(rowY: 100, rowHeight: 40), 0, "a row in the top half scrolls to the top")
        XCTAssertEqual(g.centeredOffset(rowY: 1980, rowHeight: 20), 1400, "clamped to the end")
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 41), 721, "half of an odd gap floors to the pixel")
        XCTAssertEqual(g.centeredOffset(rowY: 1000, rowHeight: 700), 1000, "a row taller than the viewport goes to the top")
        XCTAssertNil(LoomRevealGeometry(viewport: 600, insetTop: 0, insetBottom: 0, contentHeight: 400, scale: 2).centeredOffset(rowY: 100, rowHeight: 40))
    }

    func testCentreMathsWithInsets() {
        let g = LoomRevealGeometry(viewport: 600, insetTop: 50, insetBottom: 0, contentHeight: 2050, scale: 2)
        XCTAssertEqual(g.centeredOffset(rowY: 1050, rowHeight: 40), 770)
        XCTAssertEqual(g.centeredOffset(rowY: 60, rowHeight: 40), 50)
        XCTAssertEqual(g.centeredOffset(rowY: 2030, rowHeight: 20), 1450)
        let bottom = LoomRevealGeometry(viewport: 600, insetTop: 50, insetBottom: 30, contentHeight: 2080, scale: 1)
        XCTAssertEqual(bottom.centeredOffset(rowY: 1050, rowHeight: 41), 786)
        XCTAssertEqual(bottom.centeredOffset(rowY: 2040, rowHeight: 41), 1480)
    }

    func testSelectorAndSwitchRowsCarryTheirId() throws {
        let view = try makeView(cards(6))
        for i in 0..<6 { XCTAssertNotNil(view.element(id: "r\(i)"), "r\(i)") }
        XCTAssertFalse(view.reveal(id: "missing"))
    }
}
