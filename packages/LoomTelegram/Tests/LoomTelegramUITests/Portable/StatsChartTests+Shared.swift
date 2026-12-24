import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class StatsChartTests: WindowTestCase {
    func makeView(_ charts: [Value]) throws -> LoomView {
        let source = """
        state charts = []
        Screen {
            for chart in charts key chart.id {
                SectionGap()
                Header(text: chart.id)
                StatsChart(chart: chart).id(chart.id)
            }
            SectionGap()
        }
        """
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let frame = CGRect(x: 0, y: 0, width: 600, height: 1200)
        let view = LoomView(document: doc, initialState: ["charts": .list(charts)], frame: frame)
        view.media = { _, _ in
            XCTFail("A statistics chart requested a native control")
            return nil
        }
        return mountTestView(view, windows: &windows)
    }

    func testStatsChartResolvesRawKindRangeAndOptions() throws {
        let day: Double = 86_400
        let base: Double = 1_700_000_000
        let x: [Value] = (0..<120).map { .double(base + Double($0) * day) }
        let rawChart: Value = [
            "id": "revenue", "state": "chart", "source": "revenue#1", "kind": "currency",
            "x": .list(x), "currency": "TON", "rate": 5.25, "zoomable": false, "zoomed": false,
            "series": [["id": "y0", "name": "Revenue", "color": "#3497ED", "values": .list((0..<120).map { .double(Double($0)) })]],
        ]
        let view = try makeView([rawChart])
        let plot = try XCTUnwrap(view.element(id: "revenue#1"))
        let options = ChartOptions.parse(plot.style.chartOptions)
        XCTAssertEqual(plot.style.chartType, "stackedBars")
        XCTAssertEqual(options.currency, "TON")
        XCTAssertEqual(options.rate, 5.25)
        XCTAssertEqual(options.xFormat, .day)
        XCTAssertFalse(options.dualAxis)
        XCTAssertFalse(options.zoomToPie)
        XCTAssertEqual(options.minRange, 0.05)
    }
}
