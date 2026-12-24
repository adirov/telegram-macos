import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

extension StatsChartTests {
    private func chart(_ id: String, state: String = "chart", revision: Int = 1) -> Value {
        [
            "id": .string(id), "state": .string(state), "source": .string("\(id)#\(revision)"), "seriesCount": 2,
            "type": "line", "x": [0, 1, 2], "range": [0, 1],
            "series": [
                ["id": "y0", "name": "Joined", "color": "#3497ED", "values": [1, 4, 3]],
                ["id": "y1", "name": "Left", "color": "#F34C44", "values": [2, 1, 3]],
            ],
        ]
    }

    func testChartUsesLayerRenderingAndLegacyCardInsets() throws {
        let view = try makeView([chart("growth")])
        let plot = try XCTUnwrap(view.element(id: "growth#1"))
        let card = try XCTUnwrap(view.element(id: "growth"))
        XCTAssertTrue(plot.renderObject is ChartLayer)
        XCTAssertEqual(view.rect(of: plot).size, CGSize(width: 532, height: 250))
        XCTAssertEqual(view.rect(of: card).height, 362)
        XCTAssertEqual(view.rect(of: plot).minX - view.rect(of: card).minX, 34)
    }

    func testSkeletonHandoffKeepsTheNextChartInPlace() throws {
        let view = try makeView([chart("growth", state: "skeleton"), chart("hours")])
        let next = try XCTUnwrap(view.element(id: "hours#1"))
        let frame = view.rect(of: next)
        let skeleton = try XCTUnwrap(view.element(id: "growth#1"))
        XCTAssertEqual(skeleton.frame.height, 338)

        view.runtime.set("charts", .list([chart("growth", revision: 2), chart("hours")]))
        view.updateNow()
        XCTAssertTrue(view.element(id: "growth#2")?.renderObject is ChartLayer)
        XCTAssertTrue(view.element(id: "hours#1") === next)
        XCTAssertEqual(view.rect(of: next), frame)
    }
}
