@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientStickersTests: XCTestCase {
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

    func testBannedRightsExplainThemselves() {
        let everyone = labels.text("Channel.Persmission.Denied.SendStickers.DefaultRestrictedText")
        XCTAssertEqual(labels.restriction(group(), .banSendStickers, "SendStickers"), "")
        XCTAssertEqual(labels.restriction(group(.banSendStickers), .banSendStickers, "SendStickers"), everyone)
        XCTAssertEqual(labels.restriction(group(.banSendStickers), .banSendGifs, "SendGifs"), "")
        let forever = group(personal: TelegramChatBannedRights(flags: .banSendGifs, untilDate: Int32.max))
        XCTAssertEqual(labels.restriction(forever, .banSendGifs, "SendGifs"), labels.text("Channel.Persmission.Denied.SendGifs.Forever"))
        let timed = labels.restriction(group(personal: TelegramChatBannedRights(flags: .banSendGifs, untilDate: 1_900_000_000)), .banSendGifs, "SendGifs")
        XCTAssertTrue(timed.contains("2030"), timed)
    }

    func testObstaclesForStickersAndEmoji() {
        let plain = ClientStickerFile(source: ClientSampleStickers.shapes.items[0].file, origin: .recent), locked = ClientStickerFile(source: ClientSampleStickers.shapes.items[2].file, origin: .recent)
        let crown = ClientStickerFile(source: ClientSampleStickers.crowns.items[0].file, origin: .emoji)
        var header = ClientChatHeader()
        func obstacle(_ pick: ClientStickerPanel.Pick, editing: Bool = false, premium: Bool = false, own: Bool = false) -> String? {
            labels.obstacle(pick, header, isEditing: editing, isPremium: premium, isOwnChat: own, now: 100)
        }
        XCTAssertNil(obstacle(.sticker(plain)))
        XCTAssertEqual(obstacle(.sticker(plain), editing: true), labels.text("Chat.Edit.Attach.Error"))
        XCTAssertEqual(obstacle(.sticker(locked)), labels.text("Stickers.Preview.Premium"))
        XCTAssertNil(obstacle(.sticker(locked), premium: true))
        XCTAssertEqual(obstacle(.emoji(crown))?.contains("]"), false)
        XCTAssertNil(obstacle(.emoji(crown), premium: true))
        XCTAssertNil(obstacle(.emoji(crown), own: true))
        (header.isSlow, header.slowUntil) = (true, 165)
        XCTAssertEqual(obstacle(.gif(plain)), labels.text("Channel.SlowMode.ToolTip", "1", "05"))
        XCTAssertNil(obstacle(.emoji(crown), premium: true))
        header.slowUntil = 100
        XCTAssertNil(obstacle(.gif(plain)))
        header.gifsNote = "No GIFs"
        XCTAssertEqual(obstacle(.gif(plain)), "No GIFs")
        XCTAssertNil(obstacle(.sticker(plain)))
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
        XCTAssertEqual(ClientStickerFeed.standard.map(\.kind), ["smiles", "animals", "food", "activity", "travel", "objects", "symbols", "flags"])
        for section in ClientStickerFeed.standard {
            XCTAssertGreaterThan(section.items.count, 50, section.kind)
            XCTAssertEqual(Set(section.items.map(\.id)).count, section.items.count, section.kind)
        }
    }

    func testPickingFromThePanel() throws {
        let sample = try SampleApp(self, opensSettings: false), window = try XCTUnwrap(sample.app.window), peer = ClientSampleChannels.club.id
        try sample.tap("Kite Club")
        try sample.settle("composer") { sample.shows("picker-open") }
        func last(_ done: @escaping (Message) -> Bool) -> Message? {
            first(sample.account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 5, fixedCombinedReadStates: nil,
                                                                            topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0.entries.last?.message }) { $0.map(done) == true }.flatMap { $0 }
        }
        func field() -> String { window.value("draft").asString ?? "" }

        window.type("Hi ")
        try sample.tap("picker-open")
        try sample.settle("emoji") { sample.shows("emoji.recent.👋") }
        XCTAssertFalse(sample.shows("emoji.flags.🇳🇴"))
        try sample.tap("emoji.recent.👋")
        XCTAssertEqual(field(), "Hi 👋")
        window.type("!")
        XCTAssertEqual(field(), "Hi 👋!", "The field lost the focus")

        let grid = try XCTUnwrap(sample.app.screens["picker"])
        grid.root.forEachDescendant { if $0.style.id == "strip" { $0.scrollOffset.x = 120 } }
        sample.draw(2)
        try sample.tap("tab.pack\(ClientSampleStickers.gems.id.namespace).23")
        let gem = "a.pack\(ClientSampleStickers.gems.id.namespace).23.\(ClientSampleStickers.gems.items[0].file.fileId.id)"
        try sample.settle("custom emoji") { sample.shows(gem) }
        XCTAssertGreaterThan(grid.scroller?.scrollOffset.y ?? 0, 1000)
        try sample.tap(gem)
        XCTAssertEqual(field(), "Hi 👋!💎")
        sample.press("enter")
        let written = last { $0.text == "Hi 👋!💎" }
        let marks = written?.attributes.compactMap { ($0 as? TextEntitiesMessageAttribute)?.entities }.first
        XCTAssertEqual(marks, [MessageTextEntity(range: 6 ..< 8, type: self.gem(ClientSampleStickers.gems.items[0].file.fileId.id))])

        try sample.tap("panel.stickers")
        let recent = ClientSampleStickers.ducks.items[1].file.fileId
        try sample.settle("stickers") { sample.shows("sticker.recent.\(recent.id)") }
        XCTAssertFalse(sample.shows("sticker.pack\(ClientSampleStickers.shapes.id.namespace).22.\(ClientSampleStickers.shapes.items[11].file.fileId.id)"))
        try sample.tap("sticker.recent.\(recent.id)")
        XCTAssertNotNil(last { ($0.media.first as? TelegramMediaFile)?.fileId == recent })
        XCTAssertFalse(window.value("picker").isTruthy)

        try sample.tap("picker-open")
        try sample.tap("panel.gifs")
        let gif = ClientSampleStickers.gifs[0].fileId
        try sample.tap("gif.\(gif.id)")
        XCTAssertNotNil(last { ($0.media.first as? TelegramMediaFile)?.fileId == gif })

        window.type("kept")
        try sample.tap("picker-open")
        try sample.settle("panel") { sample.shows("panel-tabs") }
        Desktop.screen = window
        defer { Desktop.screen = nil }
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
        try sample.settle("closed panel") { !window.value("picker").isTruthy }
        XCTAssertEqual(field(), "kept")
        try sample.tap("picker-open")
        try sample.settle("panel") { sample.shows("panel-tabs") }
        try sample.tap("picker-outside")
        try sample.settle("closed panel") { !window.value("picker").isTruthy }
        window.type("!")
        XCTAssertEqual(field(), "kept!")
    }
}
