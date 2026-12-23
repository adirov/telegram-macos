@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientChatSearchTests: XCTestCase {
    override func tearDown() { Desktop.screen = nil }

    private func chat() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { sample.app.screens["chats"]?.send("open", [.string("chat-\(PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7)).toInt64())")]) == true && sample.shows("history") }
        try sample.settle("messages") { sample.texts().contains("New layouts are out for every size") }
        Desktop.screen = sample.app.window
        return sample
    }

    private func press(_ name: String, _ sample: SampleApp, _ modifiers: UInt32 = 0) throws {
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name))), modifiers)
        sample.draw(2)
    }

    private func status(_ sample: SampleApp) -> String { sample.texts("seek").first { $0.contains(" of ") || $0 == "No Results" } ?? "" }

    func testTheShortcutOpensTheFieldAndEscapeClosesIt() throws {
        let sample = try chat()
        sample.type("draft")
        try press("f", sample, 18)
        try sample.settle("field") { sample.shows("seek") }
        sample.draw(3)
        sample.type("badge")
        try sample.settle("first result") { status(sample) == "1 of 25" }
        try sample.settle("jump") { sample.texts().contains { $0.contains("faq#146") } }
        XCTAssertFalse(sample.app.window?.value("seek").fields?["newer"]?.isTruthy ?? true)
        try press("enter", sample)
        XCTAssertEqual(status(sample), "2 of 25")
        try press("enter", sample)
        XCTAssertEqual(status(sample), "3 of 25")
        try press("enter", sample, 1)
        XCTAssertEqual(status(sample), "2 of 25")
        try sample.tap("seek-older")
        XCTAssertEqual(status(sample), "3 of 25")
        try sample.tap("seek-newer")
        XCTAssertEqual(status(sample), "2 of 25")
        try press("escape", sample)
        XCTAssertEqual(sample.app.window?.value("seek"), .null)
        try sample.settle("header") { sample.shows("header") }
        sample.draw(3)
        sample.type(" goes on")
        XCTAssertEqual(sample.app.window?.value("draft").asString, "draft goes on")
    }

    func testTheMenuOpensTheSearchThatSaysWhenNothingIsFound() throws {
        let sample = try chat()
        try sample.tap("chat-menu")
        try sample.pick("Search")
        try sample.settle("field") { sample.shows("seek") }
        sample.draw(3)
        XCTAssertEqual(status(sample), "")
        sample.type("zebra")
        XCTAssertEqual(status(sample), "")
        try sample.settle("nothing") { status(sample) == "No Results" }
        try press("enter", sample)
        XCTAssertEqual(status(sample), "No Results")
        try sample.tap("seek-close")
        XCTAssertFalse(sample.shows("seek"))
    }

    func testOlderResultsLoadBeforeTheLastOneIsReached() throws {
        let sample = try chat()
        try press("f", sample, 18)
        try sample.settle("field") { sample.shows("seek") }
        sample.draw(3)
        sample.type("note")
        try sample.settle("results") { status(sample).hasPrefix("1 of ") }
        let total = Int(status(sample).dropFirst(5)) ?? 0
        XCTAssertGreaterThan(total, 45)
        for index in 2 ... 45 {
            try sample.settle("result \(index)") { sample.app.window?.value("seek").fields?["older"]?.isTruthy == true }
            try press("enter", sample)
            XCTAssertEqual(status(sample), "\(index) of \(total)")
        }
    }
}
