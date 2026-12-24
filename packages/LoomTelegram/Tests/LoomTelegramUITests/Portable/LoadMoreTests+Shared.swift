import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoadMoreTests: WindowTestCase {
    func testGate() {
        var gate = LoomLoadMoreGate()
        let page = LoomLoadMore(id: "a", threshold: 100, token: .int(1))
        XCTAssertFalse(gate.fire(page, remaining: 101))
        XCTAssertTrue(gate.fire(page, remaining: 100))
        XCTAssertFalse(gate.fire(page, remaining: 0))
        XCTAssertTrue(gate.fire(LoomLoadMore(id: "a", threshold: 100, token: .int(2)), remaining: 0))
        XCTAssertFalse(gate.fire(LoomLoadMore(id: "a", threshold: 100, hasMore: false, token: .int(3)), remaining: 0))
    }

    func testRejectsUnknownLabel() {
        XCTAssertThrowsError(try LoomCompiler.compile("ScrollView { VStack {}.loadMore(direction: \"start\") }", prelude: LoomPrelude.telegram))
    }
}
