import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class BackgroundsTests: WindowTestCase {
    override func tearDown() {
        closeTestWindows(detach: true)
        super.tearDown()
    }

    func makeView(_ source: String, theme: LoomTheme = .light) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: theme, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        return mountTestView(view, windows: &windows)
    }

    func testQueuedFlushAfterUpdateNowDoesNothing() throws {
        let view = try makeView("state c = \"red\"\nVStack { Rect().frame(width: 20, height: 20).background(c) }")
        var updates = 0
        view.onUpdate = { _ in updates += 1 }
        view.runtime.set("c", .string("blue"))
        view.updateNow()
        XCTAssertEqual(updates, 1)
        drainMainQueue()
        XCTAssertEqual(updates, 1)
        view.runtime.set("c", .string("green"))
        drainMainQueue()
        drainMainQueue()
        XCTAssertEqual(updates, 2)
    }

    func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}
