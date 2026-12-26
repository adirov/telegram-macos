import PlatformServices
import InputDataUI
import LoomCore
import LoomTelegramAPI
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public func openGiftAuctionPreview(_ gift: StarGift, context: any AccountContextProtocol, preparesSelfGift: Bool = false, window: PlatformWindow, onResult: @escaping (Value) -> Void) {
    var prepared: LoomScreenModal?
    let preview = GiftUpgradePreview(id: gift.giftId, context: context) { attributes in
        prepared = giftSelfAuction(gift, attributes, context: context)
        return prepared != nil
    }
    LoomScreens.present("stars.auctionpreview", context: context, state: ["giftId": .int(Int(gift.giftId)), "prepareSelfGift": .bool(preparesSelfGift)], native: ["preview": preview], window: window, onResult: { result in
        if result == "prepared", let prepared { LoomScreens.present(prepared, for: context.hostWindow) }
        onResult(result)
    })
}

func prepareGift(_ id: Int64, _ context: any AccountContextProtocol, _ call: LoomCall, _ prepare: @escaping ([StarGift.UniqueGift.Attribute]) -> Bool) {
    call.complete(context.engine.payments.getStarGiftUpgradeAttributes(giftId: id), value: { .bool($0.map(prepare) ?? false) })
}

private final class GiftUpgradePreview: LoomScreenLibrary, LoomPageBackend {
    private let id: Int64, context: any AccountContextProtocol, prepare: ([StarGift.UniqueGift.Attribute]) -> Bool

    init(id: Int64, context: any AccountContextProtocol, prepare: @escaping ([StarGift.UniqueGift.Attribute]) -> Bool) {
        (self.id, self.context, self.prepare) = (id, context, prepare)
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .prepareGift(gift) = write.fields else { return false }
        prepareGift(Int64(gift), context, call) { [self] in id == Int64(gift) && prepare($0) }
        return true
    }
}
