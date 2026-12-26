import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public final class GiftCatalogAssets: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, peerId: PeerId, profile: ProfileGiftsContext?
    private let avatars: any LoomPeerAvatarSource
    private let cards: GiftCardsLoom
    private weak var stickers: LoomStickerFiles?
    private var peer: EnginePeer?, disallowed: TelegramDisallowedGifts = []
    private var lockedGiftInfo: (id: String, text: String, entities: [MessageTextEntity])?
    private var prepared: LoomScreenModal?
    private var appearance: Appearance?
    private typealias Asset = (option: GiftCardAsset, revision: Int)
    private var previous: [String: Asset] = [:], items: [String: Asset] = [:], revision = 0
    private var auction: GiftAuctionContext?, owned: ProfileGiftsContext?
    private var available: [String: StarGift.Gift] = [:], transferable: [String: ProfileGiftsContext.State.StarGift] = [:]

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer("peerId") ?? arguments.peer("recipient") else { return nil }
        (self.context, self.peerId, profile) = (context, peerId, arguments.native("profile"))
        avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { LoomFont.avatar($0.width > 80 ? 18 : 13) })
        cards = GiftCardsLoom(context: context, fallback: avatars)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["selfGift"] = .bool(peerId == context.peerId)
        (screen.layers, screen.images) = (cards.layers, cards.images)
    }

    public func attach(_ screen: LoomScreenController) {
        stickers = screen.stickerFiles
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .giftCatalog else { return nil }
        typealias Recipient = TelegramEngine.EngineData.Item.Peer
        let engine = context.engine, id = peerId, jobs = DisposableSet()
        let owned = ProfileGiftsContext(account: context.account, peerId: context.peerId, filter: [.unique, .displayed, .hidden])
        self.owned = owned
        let recipient = engine.data.subscribe(Recipient.Peer(id: id), Recipient.Birthday(id: id), Recipient.DisallowedGifts(id: id))
        var cached: [StarGift.Gift] = []
        jobs.add(engine.peers.fetchAndUpdateCachedPeerData(peerId: id).startStrict())
        jobs.add(engine.payments.keepStarGiftsUpdated().startStrict())
        jobs.add((combineLatest(recipient, engine.payments.cachedStarGifts(), owned.state, appearanceSignal) |> deliverOnMainQueue).start(next: { [self] recipient, gifts, owned, _ in
            guard let peer = recipient.0 else { return }
            let denied: TelegramDisallowedGifts = id == context.peerId ? [] : recipient.2 ?? [], products = prepare(peer, denied)
            if let gifts { cached = gifts.compactMap(\.generic) }
            (available, transferable) = ([:], [:])
            let rows = cached.compactMap { gift -> Value? in
                let item = "stars.\(gift.id)"
                guard available[item] == nil, case let .record(card) = self.card(item, .initialize(gift)) else { return nil }
                available[item] = gift
                return .record(card.merging(["birthday": .bool(gift.flags.contains(.isBirthdayGift)), "limit": .integer(gift.perUserLimit?.total ?? 0)]))
            }
            var seen = Set<Int64>()
            let collectibles = owned.filteredGifts.compactMap { gift -> Value? in
                guard let unique = gift.gift.unique, seen.insert(unique.id).inserted else { return nil }
                let item = "owned.\(unique.id)"
                if !denied.contains(.unique) { transferable[item] = gift }
                return collectible(item, gift, unique)
            }
            emit(LoomAppDataUpdate(["ready": true, "peerId": .peerKey(id), "peerName": .string(peer._asPeer().displayTitle), "avatar": .string(id.avatarName),
                "user": .bool(id.namespace == Namespaces.Peer.CloudUser), "channel": .bool(id.namespace == Namespaces.Peer.CloudChannel),
                "birthMonth": .optionalInt(recipient.1?.month), "birthDay": .optionalInt(recipient.1?.day),
                "rejectsAll": .bool(denied == .All), "noPremium": .bool(denied.contains(.premium)),
                "noLimited": .bool(denied.contains(.limited)), "noUnlimited": .bool(denied.contains(.unlimited)), "noUnique": .bool(denied.contains(.unique)),
                "products": .list(products), "gifts": .list(rows), "collectibles": .list(collectibles)]))
        }))
        return { [weak self] in
            jobs.dispose()
            guard let self, self.owned === owned else { return }
            (self.owned, available, transferable) = (nil, [:], [:])
        }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .transferGift(key) = action.fields else { return false }
        var transfer: Signal<Never, TransferStarGiftError> = .fail(.generic)
        if let owned, let gift = transferable[key], let unique = gift.gift.unique {
            transfer = owned.transferStarGift(prepaid: (gift.transferStars ?? 0) == 0, reference: gift.reference ?? .peer(peerId: context.peerId, id: unique.id), peerId: peerId)
        }
        startStarGiftTransfer(transfer, window: { [window = context.hostWindow] in window })
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .giftLock(key):
            guard let gift = available[key] else { call.fail("cancelled"); break }
            guard let unlock = gift.lockedUntilDate, Double(unlock) > Date().timeIntervalSince1970 else { call.reply("available"); break }
            call.complete(context.engine.payments.checkCanSendStarGift(giftId: gift.id), value: { [self] result in
                switch result {
                case .available: return "available"
                case .failed: return "failed"
                case let .unavailable(text, entities):
                    lockedGiftInfo = (key, text, entities)
                    return "locked"
                }
            })
        case let .prepareGift(id):
            prepareGift(Int64(id), context, call) { [self] attributes in
                guard let auction, auction.gift.giftId == Int64(id), peerId == context.peerId else { return false }
                prepared = giftSelfAuction(auction.gift, attributes, context: context)
                return prepared != nil
            }
        case let .bidStatus(key):
            guard let id = key.asInt else { call.fail("invalid"); break }
            call.complete(context.giftAuctionsManager.auctionContext(for: .giftId(Int64(id))) |> take(1), value: { [self] found in
                guard let found, let gift = found.gift.generic, gift.id == Int64(id) else { return .null }
                auction = found
                return ["giftId": .int(id), "active": .bool(found.isActive), "hasVariants": .bool(gift.upgradeVariantsCount != nil),
                        "bidPeerId": found.currentBidPeerId.map { .peerKey($0) } ?? .null]
            })
        default: return false
        }
        return true
    }

    private func prepare(_ peer: EnginePeer, _ denied: TelegramDisallowedGifts) -> [Value] {
        (self.peer, disallowed) = (peer, denied)
        avatars.update([peer._asPeer()])
        previous = appearance == appAppearance ? items : [:]
        appearance = appAppearance
        items = [:]
        cards.reset()
        let (offers, (monthly, _)) = context.premiumProductsAndPrice
        var seen = Set<Int32>()
        return offers.compactMap { product -> Value? in
            let months = product.months
            guard seen.insert(months).inserted else { return nil }
            let stars = offers.first { $0.months == months && $0.giftOption.currency == XTR }
            let sticker = starsBundleStickerFile("premium_gift_\(months == 12 || months == 6 ? months : 3)")
            return card("premium.\(months)", .init(file: sticker, payment: product, starProduct: stars), [
                "months": .int(Int(months)), "amount": .int(Int(product.priceCurrencyAndAmount.amount)), "monthly": .int(Int(monthly)),
                "totalPrice": .string(product.multipliedPrice(count: 1)), "alternate": stars.map { .int(Int($0.giftOption.amount)) } ?? .null])
        }
    }

    private func collectible(_ key: String, _ gift: ProfileGiftsContext.State.StarGift, _ unique: StarGift.UniqueGift) -> Value {
        if let file = unique.file { stickers?.register(file) }
        return card(key, .initialize(gift, context: context, transferable: true), ["unique": unique.loomRecord, "cost": gift.transferStars.map { .int(Int($0)) } ?? .null])
    }

    private func card(_ key: String, _ option: GiftCardAsset, _ fields: [String: Value] = [:]) -> Value {
        let version: Int
        if let old = previous.removeValue(forKey: key), old.option == option {
            version = old.revision
        } else {
            revision += 1
            version = revision
        }
        items[key] = (option, version)
        guard case var .record(record) = cards.record(option, key: "\(key).\(version)") else { return .null }
        record["id"] = .string("gift." + key)
        record["key"] = .string(key)
        return .record(record.merging(fields))
    }

    public func open(_ destination: String, id: String, call: LoomCall) {
        let window = call.window(in: context)
        if destination == "locked", let info = lockedGiftInfo, info.id == id {
            lockedGiftInfo = nil
            let context = self.context
            var data = ModalAlertData(title: L.giftingController.giftLocked, info: "")
            data.richInfo = ModalAlertData.RichText(text: info.text, marks: LoomInputRichText.displayRecords(info.entities), size: Double(theme.fontSize), link: { offset in
                Int(offset).flatMap { context.link(in: info.text, info.entities, at: $0) { peerId, _, _, _ in context.pushChat(peerId, additional: true, reuse: .focus(.CenterEmpty)) } }
            })
            showModalAlert(for: window, data: data, completion: { _ in })
            return
        }
        guard let peer else { return }
        if destination == "premiumGift" || destination == "preview" {
            guard let item = items[id]?.option, destination == "premiumGift" ? item.payment != nil : item.nativeStarGift != nil else { return }
            var native: [String: Any] = ["option": item, "peer": peer, "restrictions": disallowed]
            if let profile { native["profile"] = profile }
            LoomScreens.present("stars.gift.preview", context: context, native: native, window: window)
            return
        }
        guard let gift = items[id]?.option.nativeStarGift else { return }
        switch destination {
        case "limitedPremium":
            context.showPremium(.limitedGift(gift), in: window)
        case "marketplace":
            LoomScreens.present("stars.marketplace", context: context, native: ["gift": gift, "peerId": peerId], window: window)
        case "unavailable":
            let transaction = StarsContext.State.Transaction(flags: [.isGift], id: "", count: .init(amount: .init(value: 0, nanos: 0), currency: .stars), date: 0, peer: .unsupported, title: "", description: "", photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil, starGift: .generic(gift), floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil, premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
            if let modal = LoomScreens.modal("stars.transaction", context: context, state: ["fromPeerId": .string(String(context.peerId.toInt64()))], native: ["transaction": transaction, "purpose": Star_TransactionPurpose.unavailableGift]) { LoomScreens.present(modal, for: window) }
        case "preparedAuction":
            if auction?.gift.giftId == gift.id, let prepared {
                self.prepared = nil
                LoomScreens.present(prepared, for: window)
            }
        case "auctionPreview":
            if let auction, auction.gift.giftId == gift.id {
                openGiftAuctionPreview(auction.gift, context: context, preparesSelfGift: peerId == context.peerId && auction.gift.generic?.upgradeVariantsCount != nil, window: window) { result in
                    if result == "join" { call.send("auctionContinue", [.string(id)]) }
                }
            }
        default:
            break
        }
    }
}
