import AppAnalytics
import AppWiring
import AvatarEditorUI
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
        var paid: [Int] = [], shown: [Value] = [], refused: [Value] = []
        func page(_ name: String, state: [String: Value] = [:], _ native: [String: Any]) throws -> LoomCall {
            let screen = try XCTUnwrap(LoomScreens.modal(name, context: context, state: state, native: native)).screen
            screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 300))
            screens.append(screen)
            return LoomCall(origin: try XCTUnwrap(screen.loomView), trust: .app, token: LoomCallToken { if case let .failure(error) = $0 { refused.append(error.value) } }) { _, _ in }
        }
        let reaction = try page("stars.reaction", ["live": (EnginePeer(person), leaders, { paid.append($0) } as (Int) -> Void)])
        let stop = backend.startScoped(try XCTUnwrap(LoomReadRequest(.paidReactions, [])), for: reaction) { shown.append($0.value) }
        waitUntil("the leaders of the stream") { !shown.isEmpty }
        stop()
        guard case let .record(details) = shown[0], case let .record(target)? = details["target"], case let .record(leader)? = details["leaders"]?.asList?.first else { return XCTFail("\(shown)") }
        XCTAssertEqual([target["id"], target["avatar"], leader["amount"], leader["mine"]], [.peerKey(id), .string(id.avatarName), 7, true])
        for _ in 0 ..< 2 { backend.perform(try XCTUnwrap(LoomActionRequest(.sendPaidReaction, [1, .null, "knob"])), reaction) }
        XCTAssertEqual(paid, [1])
        backend.write(try XCTUnwrap(LoomWriteRequest(.giftLock, ["stars.1"])), try page("stars.gifting", state: ["peerId": .peerKey(id)], [:]))
        backend.write(try XCTUnwrap(LoomWriteRequest(.buyPremium, [3])), try page("premium.gifting", ["order": PremiumGiftOrder(context: context, recipients: [id])]))
        XCTAssertEqual(refused, ["cancelled", "cancelled"])
        let shipping = try call(from: context), asked: Value = ["field": "email"]
        _ = screens.last?.hostObject("page") { CheckoutShippingRequest(context, .slug("coffee"), asked, analytics: Analytics.shared.unresolvedContext()) }
        _ = backend.startScoped(try XCTUnwrap(LoomReadRequest(.requestedInfo, [])), for: shipping) { shown = [$0.value] }
        XCTAssertEqual(shown, [asked])
    }
}
