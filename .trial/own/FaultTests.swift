import LoomTelegram
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomDesktop
@testable import LoomUI

final class FaultTests: WindowTestCase {
    private func mounted(_ source: String, items: Int = 0, trust: LoomTrust = .untrusted, libraries: LoomLibraries? = nil) throws -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        if let libraries { context.libraries = libraries }
        let state: [String: Value] = items == 0 ? [:] : ["items": .list((0..<items).map { .int($0) })]
        let view = LoomView(document: try Document(data: LoomCompiler.compile(source).encoded()), context: context, initialState: state,
                            frame: CGRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        return mountTestView(view, windows: &windows)
    }

    private let list = """
    state items = []
    ScrollView { List(spacing: 0) { for item in items key item { Rect().frame(height: 40).fillWidth().id("r\\(item)") } } }.fillWidth().fillHeight()
    """

    private func scroll(_ view: LoomView) throws -> Element { try XCTUnwrap(view.firstScroll()) }

    func testAMinimalRevealWaitsForItsRow() throws {
        let view = try mounted(list, items: 40)
        view.revealMinimalWhenReady(id: "r250", edge: "bottom")
        view.updateNow()
        XCTAssertEqual(view.pendingReveal?.id, "r250")
    }

    func testARevealCentresItsRow() throws {
        let view = try mounted(list, items: 40)
        view.revealWhenReady(id: "r10", flash: false)
        runTestFrames(1)
        XCTAssertEqual(try scroll(view).scrollOffset.y, 400 - (300 - 40) / 2)
    }

    func testAMinimalRevealLeavesThePreviousRowVisible() throws {
        let view = try mounted(list, items: 40)
        view.revealMinimalWhenReady(id: "r10", edge: "bottom", previous: "r9")
        runTestFrames(1)
        XCTAssertEqual(try scroll(view).scrollOffset.y, 400 - (300 - 40) + 40)
    }

    func testAMinimalRevealKeepsTheTopEdge() throws {
        let view = try mounted(list, items: 40)
        view.revealMinimalWhenReady(id: "r10", edge: "top")
        runTestFrames(1)
        XCTAssertEqual(try scroll(view).scrollOffset.y, 400)
    }

    func testAWheelEndsAWaitingReveal() throws {
        let view = try mounted(list, items: 40)
        view.revealMinimalWhenReady(id: "r250", edge: "bottom")
        XCTAssertNotNil(view.pendingReveal)
        sendScrollWheel(view, dx: 0, dy: -40, phase: 2)
        XCTAssertGreaterThan(try scroll(view).scrollOffset.y, 0)
        XCTAssertNil(view.pendingReveal)
    }

    func testAReleasedViewFinishesItsReveal() throws {
        let document = try Document(data: LoomCompiler.compile("Text(\"a\")").encoded())
        var finished = 0
        weak var released: LoomView?
        do {
            let view = LoomView(document: document)
            view.revealMinimalWhenReady(id: "missing", edge: "bottom", placementCompletion: { finished += 1 })
            released = view
        }
        XCTAssertNil(released)
        XCTAssertEqual(finished, 1)
    }

    func testASecondClickOfADoubleClickDoesNotActivateATableRow() throws {
        let view = try mounted("""
        meta tableRowPointerActivation = true
        VStack { Rect().frame(height: 40).fillWidth().id("row").onTap { emit("open") } }
        """)
        var opens = 0
        view.onEmit = { name, _ in if name == "open" { opens += 1 } }
        let row = try XCTUnwrap(view.element(id: "row"))
        for clicks in [1, 2] {
            sendMouse(.primaryDown, view, row, x: 20, clicks: clicks)
            sendMouse(.primaryUp, view, row, x: 20, clicks: clicks)
        }
        XCTAssertEqual(opens, 1)
    }

    func testAnActionKnowsTheClickedElement() throws {
        let view = try mounted("VStack { Rect().frame(height: 40).fillWidth().id(\"row\").onTap { emit(\"open\") } }")
        var clicked: [String?] = []
        view.onEmit = { [weak view] _, _ in clicked.append(view?.activeElement?.style.id) }
        sendClick(view, CGPoint(x: 20, y: view.rect(of: try XCTUnwrap(view.element(id: "row"))).midY))
        XCTAssertEqual(clicked, ["row"])
    }

    func testTrustSetAfterCreationReachesTheDocument() throws {
        let view = try mounted("Text(\"a\")")
        view.trust = .app
        XCTAssertEqual(view.runtime.trust, .app)
        view.trust = .untrusted
        XCTAssertEqual(view.runtime.trust, .untrusted)
    }

    func testTrustGivenAtCreationReachesTheDocument() throws {
        XCTAssertEqual(try mounted("Text(\"a\")", trust: .app).runtime.trust, .app)
    }

    private func revealing(_ trust: LoomTrust, later: LoomTrust? = nil) throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.reveal") { args, call in (call.origin as? LoomView)?.revealWhenReady(id: args[0].text, flash: false) }
        let source = "import ui\non appear() { ui.reveal(\"late\") }\nText(\"a\")"
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try LoomCompiler.compile(source, libraries: libraries, trust: .app), context: context, frame: CGRect(x: 0, y: 0, width: 400, height: 300), trust: trust)
        if let later { view.trust = later }
        XCTAssertTrue(view.handle("appear"))
        return view
    }

    func testAnActionRunsWithTrustGivenAtCreation() throws { XCTAssertEqual(try revealing(.app).pendingReveal?.id, "late") }

    func testAnActionRunsWithTrustSetLater() throws { XCTAssertEqual(try revealing(.untrusted, later: .app).pendingReveal?.id, "late") }

    private func reported(afterFrames wait: Bool) throws -> [CGFloat] {
        let view = try mounted(list, items: 40)
        var offsets: [CGFloat] = []
        view.onScroll = { offsets.append($0.scrollOffset.y) }
        if wait { runTestFrames(0.2) }
        view.scroll(try scroll(view), toOffset: 100, animated: false)
        runTestFrames(0.2)
        return offsets
    }

    func testAScrollRightAfterAnObserverIsAddedIsReported() throws { XCTAssertEqual(try reported(afterFrames: false), [100]) }

    func testAScrollAfterAFrameIsReported() throws { XCTAssertEqual(try reported(afterFrames: true), [100]) }

    func testAUserScrollIsReportedOnTheNextFrameAfterTheRevealEnds() throws {
        let view = try mounted(list, items: 40)
        let scroll = try scroll(view)
        var events: [String] = []
        view.onScroll = { _ in events.append("didScroll") }
        view.revealMinimalWhenReady(id: "r250", edge: "bottom", placementCompletion: { events.append("cancelled") })
        view.scrollByUser(scroll, by: 40)
        XCTAssertEqual(events, ["cancelled"])
        runTestFrames(0.1)
        XCTAssertEqual(events, ["cancelled", "didScroll"])
    }

    func testAUserScrollIsNotTakenForAReveal() throws {
        let view = try mounted(list, items: 40)
        let scroll = try scroll(view)
        var origins: [Bool] = []
        view.onScroll = { [weak view] _ in origins.append(view?.isPlacingMinimalReveal == true) }
        view.revealMinimalWhenReady(id: "r20", edge: "bottom")
        runTestFrames(0.2)
        XCTAssertEqual(origins, [true])
        view.scrollByUser(scroll, by: 40)
        runTestFrames(0.1)
        XCTAssertEqual(origins, [true, false])
    }
}
