@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientEntertainmentTests: XCTestCase {
    private var labels: ClientLabels!

    override func setUpWithError() throws {
        labels = try SamplePeers.labels()
    }

    private func gem(_ id: Int64) -> MessageTextEntityType { .CustomEmoji(stickerPack: nil, fileId: id) }

    private func group(_ flags: TelegramChatBannedRightsFlags = [], personal: TelegramChatBannedRights? = nil) -> TelegramChannel {
        TelegramChannel(id: SamplePeers.id(70, Namespaces.Peer.CloudChannel), accessHash: nil, title: "", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])),
                        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: personal, defaultBannedRights: TelegramChatBannedRights(flags: flags, untilDate: 0), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testBannedRights() {
        typealias Ban = ClientStickerSources.Ban
        XCTAssertNil(Ban(group(), .banSendStickers))
        XCTAssertEqual(Ban(group(.banSendStickers), .banSendStickers)?.isPersonal, false)
        XCTAssertNil(Ban(group(.banSendStickers), .banSendGifs))
        XCTAssertEqual(Ban(group(personal: TelegramChatBannedRights(flags: .banSendGifs, untilDate: 1_900_000_000)), .banSendGifs), Ban(until: 1_900_000_000, isPersonal: true))
    }

    func testObstaclesForStickersAndEmoji() {
        let plain = ClientStickerFile(ClientSampleStickers.shapes.items[0].file, .recent), crown = ClientStickerFile(ClientSampleStickers.crowns.items[0].file, .emoji)
        var header = ClientChatHeader()
        func obstacle(_ pick: ClientStickerPanel.Pick, editing: Bool = false) -> String? { labels.obstacle(pick, header, isEditing: editing, now: 100) }
        XCTAssertNil(obstacle(.sticker(plain, silent: false)))
        XCTAssertEqual(obstacle(.sticker(plain, silent: false), editing: true), labels.text("Chat.Edit.Attach.Error"))
        XCTAssertNil(obstacle(.emoji(crown), editing: true))
        (header.isSlow, header.slowUntil) = (true, 165)
        XCTAssertEqual(obstacle(.gif(plain, silent: false)), labels.text("Channel.SlowMode.ToolTip", "1", "05"))
        XCTAssertNil(obstacle(.emoji(crown)))
        header.slowUntil = 100
        XCTAssertNil(obstacle(.gif(plain, silent: false)))
    }

    func testCustomEmojiGoInAtTheCursorAndMoveWithTheText() {
        var shown = FieldText(text: "", selection: 0 ..< 0)
        let composer = ClientComposer(write: { shown = $0 }), files = ClientSampleStickers.gems.items.prefix(2).map { $0.file._parse() }
        func marks() -> [Range<Int>] { composer.input.formatted.entities.filter { [gem(files[0].fileId.id), gem(files[1].fileId.id)].contains($0.type) }.map(\.range) }
        composer.show(Updated_ChatTextInputState(string: "ab", selectionRange: 1 ..< 1))
        composer.insert("💎", emoji: files[0])
        XCTAssertEqual(shown, FieldText(text: "a💎b", selection: 3 ..< 3))
        composer.insert("💎", emoji: files[1])
        XCTAssertEqual(marks(), [1 ..< 3, 3 ..< 5])
        composer.show(Updated_ChatTextInputState(string: composer.input.string, attributes: composer.input.attributes, selectionRange: 0 ..< 3))
        composer.insert("x")
        XCTAssertEqual(shown.text, "x💎b")
        XCTAssertEqual(marks(), [1 ..< 3])
    }

    func testStandardEmojiHaveEveryCategory() {
        let segments = ClientStickerFeed.segments.asList ?? []
        XCTAssertEqual(segments.compactMap { $0.fields?["id"]?.asInt }, Array(1 ... 8))
        for segment in segments {
            let glyphs = (segment.fields?["glyphs"]?.asList ?? []).compactMap(\.asString)
            XCTAssertGreaterThan(glyphs.count, 50)
            XCTAssertEqual(Set(glyphs).count, glyphs.count)
        }
    }

    func testPickingFromThePanel() throws {
        let sample = try SampleApp(self, opensSettings: false), window = try XCTUnwrap(sample.app.window), peer = ClientSampleChannels.club.id
        try sample.tap("Kite Club")
        try sample.settle("composer") { sample.shows("composer.tap.entertainments") }
        func last(_ done: @escaping (Message) -> Bool) -> Message? {
            first(sample.account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 5, fixedCombinedReadStates: nil,
                                                                            topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0.entries.last?.message }) { $0.map(done) == true }.flatMap { $0 }
        }
        func field() -> String { window.value("draft").asString ?? "" }

        window.type("Hi ")
        try sample.tap("composer.tap.entertainments")
        try sample.settle("emoji") { sample.shows("u.s0_0_👋") }
        let panel = try XCTUnwrap(sample.app.main?.stickers), page = try XCTUnwrap(panel.pages["emoji"])
        try sample.tap("u.s0_0_👋")
        XCTAssertEqual(field(), "Hi 👋")
        window.type("!")
        XCTAssertEqual(field(), "Hi 👋!", "The field lost the focus")

        page.send("toggleSearch")
        sample.draw(3)
        for letter in "hel" {
            sample.type(String(letter))
            sample.draw(3)
        }
        XCTAssertEqual(page.value("query").asString, "hel", "The search lost the focus")
        XCTAssertEqual(field(), "Hi 👋!")
        page.send("toggleSearch")
        sample.draw(3)

        let file = ClientSampleStickers.gems.items[0].file.fileId, gem = "a.set_\(ClientSampleStickers.gems.id.id).\(file.namespace)_\(file.id)"
        page.send("selectPackTab", [.string(String(ClientSampleStickers.gems.id.id))])
        try sample.settle("custom emoji") { sample.shows(gem) }
        sample.draw(4)
        XCTAssertGreaterThan(page.scroller?.scrollOffset.y ?? 0, 1000)
        try sample.tap(gem)
        XCTAssertEqual(field(), "Hi 👋!💎")
        sample.press("enter")
        let written = last { $0.text == "Hi 👋!💎" }
        let marks = written?.attributes.compactMap { ($0 as? TextEntitiesMessageAttribute)?.entities }.first
        XCTAssertEqual(marks, [MessageTextEntity(range: 6 ..< 8, type: self.gem(file.id))])

        func open(_ tab: String) throws {
            panel.screen.send("pick", [.int(try XCTUnwrap(ClientStickerPanel.tabs.firstIndex(of: tab)))])
            try sample.settle(tab) { panel.tab == tab }
        }
        try open("stickers")
        let recent = ClientSampleStickers.ducks.items[4].file.fileId
        try sample.tap("cell.recent.\(recent.id)")
        XCTAssertNotNil(last { ($0.media.first as? TelegramMediaFile)?.fileId == recent })
        XCTAssertFalse(window.value("picker").isTruthy)

        try sample.tap("composer.tap.entertainments")
        try open("gifs")
        let gif = ClientSampleStickers.gifs[0].fileId
        try sample.tap("\(gif.namespace)_\(gif.id)")
        XCTAssertNotNil(last { ($0.media.first as? TelegramMediaFile)?.fileId == gif })
        XCTAssertFalse(window.value("picker").isTruthy)

        window.type("kept")
        try sample.tap("composer.tap.entertainments")
        try sample.settle("panel") { window.value("picker").isTruthy }
        Desktop.screen = window
        defer { Desktop.screen = nil }
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
        try sample.settle("closed panel") { !window.value("picker").isTruthy }
        XCTAssertEqual(field(), "kept")
        try sample.tap("composer.tap.entertainments")
        try sample.settle("panel") { window.value("picker").isTruthy }
        try sample.tap("picker-outside")
        try sample.settle("closed panel") { !window.value("picker").isTruthy }
        window.type("!")
        XCTAssertEqual(field(), "kept!")
    }
}
