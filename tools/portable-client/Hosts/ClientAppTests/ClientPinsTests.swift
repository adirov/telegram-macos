@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientPinsTests: XCTestCase {
    private static let review = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
    private static let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))

    private func id(_ id: Int32, _ space: Int32 = Namespaces.Message.Cloud) -> MessageId { MessageId(peerId: Self.review, namespace: space, id: id) }

    private func flags(_ view: ClientPinView, _ name: String, hidden: Set<String> = []) -> [Bool] {
        (view.facts([id(10), id(20), id(30)], hidden: hidden).fields?["pins"]?.asList ?? []).map { $0.fields?[name]?.isTruthy == true }
    }

    func testOnlyPinsUpToTheNewestVisibleMessageAreInRange() {
        var view = ClientPinView()
        XCTAssertEqual(flags(view, "inRange"), [true, true, true])
        view.look([id(18), id(21), id(4, Namespaces.Message.Local)])
        XCTAssertEqual(flags(view, "inRange"), [true, true, false])
        XCTAssertEqual(flags(view, "dismissed", hidden: [ClientHiddenPins.key(id(20))]), [false, true, false])
    }

    func testAFollowedPinGivesWayToOlderOnesUntilItLeavesTheScreen() {
        var view = ClientPinView()
        view.look([id(40), id(41)])
        view.follow(id(20))
        XCTAssertEqual(flags(view, "atLimit"), [false, true, true])
        view.look([id(41), id(42)])
        XCTAssertEqual(view.followed, id(20))
        view.look([id(19), id(20)])
        XCTAssertEqual(view.followed, id(20))
        view.look([id(21), id(22)])
        XCTAssertNil(view.followed)
    }

    func testHiddenPinsAreKeptOnceAndBounded() {
        var hidden = ClientHiddenPins()
        hidden.add([id(1), id(2)])
        hidden.add([id(1)])
        XCTAssertEqual(hidden.keys, [ClientHiddenPins.key(id(2)), ClientHiddenPins.key(id(1))])
        hidden.add((10 ..< 2000).map { id($0) })
        XCTAssertEqual(hidden.keys.count, ClientHiddenPins.limit)
        XCTAssertEqual(hidden.keys.last, ClientHiddenPins.key(id(1999)))
    }

    func testTheExcerptCoversSpoilersAndKeepsOneLine() {
        XCTAssertEqual(ClientPins.excerpt("👍 the code\nis 42", [MessageTextEntity(range: 15 ..< 17, type: .Spoiler)]), "👍 the code is ⠿⠿")
        XCTAssertEqual(ClientPins.excerpt("plain", [MessageTextEntity(range: 0 ..< 5, type: .Bold)]), "plain")
    }

    private func chat(_ peer: PeerId) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { sample.app.screens["chats"]?.send("open", [.string("chat-\(peer.toInt64())")]) == true && sample.shows("history") }
        return sample
    }

    private func bar(_ sample: SampleApp) -> [String] { sample.app.window?.value("pins").isTruthy == true ? sample.texts("open") : [] }

    func testAClickJumpsToThePinAndGoesOnToTheOlderOne() throws {
        let sample = try chat(Self.review)
        try sample.settle("newest pin") { bar(sample) == ["Pinned message", "New layouts are out for every size"] }
        try sample.tap("open")
        try sample.settle("second pin") { bar(sample).last?.hasSuffix("note 96") == true && bar(sample).first == "Pinned message #2" }
        try sample.tap("open")
        try sample.settle("oldest pin") { bar(sample).first == "Pinned message #1" }
        XCTAssertTrue(sample.texts().contains { $0.hasSuffix("note 96") })
        try sample.tap("open")
        try sample.settle("newest pin again") { bar(sample).first == "Pinned message" }
    }

    func testUnpinningAsksFirstAndUnpinAllEmptiesTheBar() throws {
        let sample = try chat(Self.review)
        try sample.settle("pins") { bar(sample).count == 2 }
        try sample.tap("dismiss")
        try sample.pick("Unpin message")
        try sample.settle("question") { sample.dialog == "Would you like to unpin this message?" }
        try sample.pick("dialog-cancel")
        sample.draw(5)
        XCTAssertEqual(bar(sample).first, "Pinned message")
        try sample.tap("dismiss")
        try sample.pick("Unpin message")
        try sample.pick("dialog-ok")
        try sample.settle("two pins") { bar(sample).last?.hasSuffix("note 96") == true }
        try sample.tap("dismiss")
        try sample.pick("Unpin All 2 Messages")
        try sample.pick("dialog-ok")
        try sample.settle("no bar") { bar(sample).isEmpty }
    }

    func testATopicShowsOnlyItsOwnPins() throws {
        let sample = try SampleApp(self, opensSettings: false), forum = ClientSample.forum.id
        let messages = try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> [Int64: Message] in
            var found: [Int64: Message] = [:]
            transaction.withAllMessages(peerId: forum, namespace: Namespaces.Message.Cloud) { message in
                if let thread = message.threadId, [3, 4].contains(thread) { found[thread] = message }
                return true
            }
            return found
        }))
        XCTAssertEqual(messages.count, 2)
        _ = first(ClientSample.pin(messages.values.map(\.id), true, sample.account.postbox))
        try sample.tap(PeerAndThreadId(peerId: forum, threadId: nil).row)
        for topic in [Int64(3), 4] {
            let place = PeerAndThreadId(peerId: forum, threadId: topic)
            try sample.tap(place.row)
            try sample.settle("the pin of topic \(topic)") { sample.history?.place == place && bar(sample).count == 2 }
            XCTAssertEqual(bar(sample), ["Pinned message", messages[topic]?.text ?? ""])
        }
    }

    func testAPinThatCannotBeRemovedIsHiddenHereOnly() throws {
        let sample = try chat(Self.mira)
        try sample.settle("pin") { bar(sample).count == 2 }
        try sample.tap("dismiss")
        try sample.settle("no bar") { bar(sample).isEmpty }
        XCTAssertEqual(sample.dialog, "")
        let pinned = first(sample.account.postbox.transaction { transaction -> Int in
            var count = 0
            transaction.withAllMessages(peerId: Self.mira, namespace: Namespaces.Message.Cloud) { count += $0.tags.contains(.pinned) ? 1 : 0; return true }
            return count
        })
        XCTAssertEqual(pinned, 1)
    }
}
