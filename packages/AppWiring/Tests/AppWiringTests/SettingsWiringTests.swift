import AppAnalytics
import AppWiring
import AvatarEditorUI
@testable import ChatListUI
@testable import ChatUI
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SettingsUI
@testable import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import XCTest

final class SettingsWiringTests: WiringTestCase {
    private var refused: [Value] = []

    private func page(_ name: String, _ context: any AccountContextProtocol, state: [String: Value] = [:], _ native: [String: Any] = [:]) throws -> LoomCall {
        let screen = try XCTUnwrap(LoomScreens.modal(name, context: context, state: state, native: native)).screen
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 300))
        screens.append(screen)
        return LoomCall(origin: try XCTUnwrap(screen.loomView), trust: .app, token: LoomCallToken { [weak self] in if case let .failure(error) = $0 { self?.refused.append(error.value) } }) { _, _ in }
    }

    private func read(_ operation: LoomAppDataRead, _ arguments: [Value] = [], _ page: LoomCall, _ backend: LoomAppDataAccountBackend) throws -> LoomRecord {
        var shown: Value?
        let stop = backend.startScoped(try XCTUnwrap(LoomReadRequest(operation, arguments)), for: page) { if shown == nil { shown = $0.value } }
        waitUntil("\(operation)") { shown != nil }
        stop()
        guard case let .record(fields)? = shown else { return ["list": shown ?? .null] }
        return fields
    }

    func testEveryAppInstallsThePagesOfTheSettings() throws {
        AppActions.unregister(.settingsDownloadAndApplyCloudTheme)
        AppHooks.install { nil }
        let context = try account()
        XCTAssertNotNil(SettingsHooks.shared.makeDrawnChatPreview(context, false))
        XCTAssertNotNil(SettingsHooks.shared.makeThemeChatPreview(context, true))
        XCTAssertTrue(AppActions.isRegistered(.settingsDownloadAndApplyCloudTheme))
    }

    func testAnAvatarFindsItsPersonWithoutThePageHandingItOver() throws {
        AppHooks.installAvatars()
        let context = try account(), id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))
        let person = TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: "Lovelace", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let stored = expectation(description: "stored")
        _ = context.account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [person]) { $1 } }.start(completed: { stored.fulfill() })
        wait(for: [stored], timeout: 30)
        var shown: LoomPixelImage?
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        let request = avatars.loadImage("peer:\(id.toInt64()):letters:30", size: CGSize(width: 120, height: 120), scale: 1) { image, _ in shown = image }
        withExtendedLifetime(avatars) { waitUntil("the letters of the person") { shown?.width == 120 } }
        request?.cancel()
    }

    func testTheStatesOfAVideoAvatarReachTheSettingsPageInOrder() {
        let states: [VideoAvatarGeneratorState] = [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error]
        var received: [SettingsAvatarVideoState] = []
        let done = expectation(description: "all states")
        let subscription = (settingsAvatarVideoImages(Signal<VideoAvatarGeneratorState, NoError> { subscriber in
            states.forEach(subscriber.putNext)
            subscriber.putCompletion()
            return EmptyDisposable
        })).start(next: { received.append($0.0) }, completed: { done.fulfill() })
        wait(for: [done], timeout: 30)
        subscription.dispose()
        XCTAssertEqual(received, [.start(thumb: "/missing/thumb.jpg"), .progress(0.5), .complete(thumb: "/missing/thumb.jpg", video: "/missing/film.mp4", keyFrame: 1.5), .error])
    }

    func testStarsAndPremiumAreAnsweredForEveryApp() {
        AppHooks.install { nil }
        XCTAssertTrue(AppActions.isRegistered(.featureShowPremiumLimit) && AppActions.isRegistered(.featureShowFileLimit) && AppActions.isRegistered(.featureShowMultigift))
        XCTAssertTrue(AppActions.isRegistered(.starsOpenMarketplaceWallet) && AppActions.isRegistered(.starsSendOnchainGiftOffer) && AppActions.isRegistered(.starsGiftMoveToGiftsAction))
        let pages: [Any.Type] = [GiftOrder.self, PaymentSheet.self, StarReceipt.self, GiftPresentation.self, GiftResaleAssets.self, GiftAlbumAssets.self, StarsScreenContext.self,
                                 GiftCatalogAssets.self, GiftModelBuilder.self, GiftCraftMedia.self, GiftBidRequest.self, StarInvoice.self]
        XCTAssertTrue(pages.allSatisfy { $0 is any LoomPageBackend.Type })
    }

    func testGiftAndPaymentPagesAnswerTheirOwnRequests() throws {
        AppHooks.install { nil }
        let context = try account(), backend = context.loomAppData, id = context.peerId
        let person = TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let leaders = [GroupCallMessagesContext.TopStarsItem(peerId: id, amount: 7, isTop: true, isMy: true, isAnonymous: false)]
        var paid: [Int] = [], shown: [Value] = []
        let reaction = try page("stars.reaction", context, ["live": (EnginePeer(person), leaders, { paid.append($0) } as (Int) -> Void)])
        let stop = backend.startScoped(try XCTUnwrap(LoomReadRequest(.paidReactions, [])), for: reaction) { shown.append($0.value) }
        waitUntil("the leaders of the stream") { !shown.isEmpty }
        stop()
        guard case let .record(details) = shown[0], case let .record(target)? = details["target"], case let .record(leader)? = details["leaders"]?.asList?.first else { return XCTFail("\(shown)") }
        XCTAssertEqual([target["id"], target["avatar"], leader["amount"], leader["mine"]], [.peerKey(id), .string(id.avatarName), 7, true])
        for _ in 0 ..< 2 { backend.perform(try XCTUnwrap(LoomActionRequest(.sendPaidReaction, [1, .null, "knob"])), reaction) }
        XCTAssertEqual(paid, [1])
        backend.write(try XCTUnwrap(LoomWriteRequest(.giftLock, ["stars.1"])), try page("stars.gifting", context, state: ["peerId": .peerKey(id)]))
        backend.write(try XCTUnwrap(LoomWriteRequest(.buyPremium, [3])), try page("premium.gifting", context, ["order": PremiumGiftOrder(context: context, recipients: [id])]))
        XCTAssertEqual(refused, ["cancelled", "cancelled"])
        let shipping = try call(from: context), asked: Value = ["field": "email"]
        _ = screens.last?.hostObject("page") { CheckoutShippingRequest(context, .slug("coffee"), asked, analytics: Analytics.shared.unresolvedContext()) }
        _ = backend.startScoped(try XCTUnwrap(LoomReadRequest(.requestedInfo, [])), for: shipping) { shown = [$0.value] }
        XCTAssertEqual(shown, [asked])
    }

    func testSettingsPagesAnswerTheirOwnRequests() throws {
        AppHooks.install { nil }
        let context = try account(), backend = context.loomAppData, everyone = SelectivePrivacySettings.enableEveryone(disableFor: [:])
        func read(_ operation: LoomAppDataRead, _ page: LoomCall) throws -> LoomRecord { try self.read(operation, [], page, backend) }
        let rule = try page("settings.privacy.selective", context, ["rule": PrivacyRuleInput(kind: .birthday, current: everyone)])
        XCTAssertEqual(try read(.privacyRule, rule)["kind"], "birthday")
        XCTAssertEqual(try read(.privacyState, page("settings.privacy", context))["loaded"], false)
        XCTAssertEqual(try read(.themeCatalog, page("settings.appearance", context))["ready"], false)
        XCTAssertEqual(try read(.passkeys, page("settings.privacy.passkeys", context, ["passkeys": [TelegramPasskey]()]))["list"], [])

        var saved: [GlobalPrivacySettings.NonContactChatsPrivacy] = []
        let fees = try page("settings.privacy.messages", context, ["noPaidMessages": everyone, "globalSettings": GlobalPrivacySettings.default,
            "updated": { saved.append($1.nonContactChatsPrivacy) } as (SelectivePrivacySettings, GlobalPrivacySettings) -> Void])
        backend.perform(try XCTUnwrap(LoomActionRequest(.setMessagePrivacy, [["mode": "contacts", "price": 0, "nanos": 0]])), fees)
        backend.perform(try XCTUnwrap(LoomActionRequest(.setMessagePrivacy, [.null])), fees)
        XCTAssertEqual(saved, [.requirePremium, .everybody])
        backend.write(try XCTUnwrap(LoomWriteRequest(.setBirthday, [.null])), rule)
        XCTAssertEqual(refused, ["cancelled"])
        let pages: [Any] = [NewThemePage.self, AppearanceThemeDraft.self, AppearanceAssets.self]
        XCTAssertTrue(pages.allSatisfy { $0 is any LoomPageBackend.Type } && AppActions.perform(.peerInfoProfilePhoto, context) is any LoomPageBackend)
    }

    func testChatPagesAnswerTheirOwnRequests() throws {
        AppHooks.install { nil }
        let context = try account(), backend = context.loomAppData, chat = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))
        let link = ExportedChatFolderLink(title: "Lab", link: "https://t.me/addlist/lab", peerIds: [chat], isRevoked: false)
        var included = ChatListFilterIncludePeers()
        included.setPeers([chat])
        let folder = ChatListFilter.filter(id: 15, title: ChatFolderTitle(text: "Lab", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: true, hasSharedLinks: true, categories: [], excludeMuted: false,
            excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [], color: nil))
        let shared = try page("folder.sharing", context, ["content": JoinCloudFolderMode.sharedLinks(filter: folder, links: [link])])
        XCTAssertEqual(try read(.invitations, [], shared, backend)["list"]?.asList?.count, 1)
        backend.write(try XCTUnwrap(LoomWriteRequest(.joinFolderInvite, [[.peerKey(chat)]])), shared)
        backend.write(try XCTUnwrap(LoomWriteRequest(.removeLink, ["other"])), shared)
        XCTAssertEqual(refused, ["generic", "generic"])
        let updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = { _, _ in }
        let sharing = try page("folder.sharelink", context, ["filter": folder, "link": link, "updated": updated])
        XCTAssertEqual(try read(.linkPeers, [], sharing, backend)["ready"], true)
        backend.write(try XCTUnwrap(LoomWriteRequest(.editLink, ["Lab", [.peerKey(context.peerId)]])), sharing)
        XCTAssertEqual(refused.last, "failed")

        let community = try page("chatlist.community", context, state: ["communityId": .peerKey(chat)])
        XCTAssertEqual(try read(.searchCommunity, [false, "", "", false, 0, "chats", "all"], community, backend)["loading"], false)
        let downloads = try page("chatlist.downloads", context, ["search": Signal<String, NoError>.single("notes")])
        XCTAssertEqual(try read(.downloadItems, [], downloads, backend)["query"], "notes")
        let pages: [Any.Type] = [ChatThemeAssets.self, GroupMessageSelection.self, RichMessageDraft.self]
        XCTAssertTrue(pages.allSatisfy { $0 is any LoomPageBackend.Type })
    }
}
