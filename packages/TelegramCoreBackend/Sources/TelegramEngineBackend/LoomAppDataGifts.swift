import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func messageFee(_ id: PeerId) -> AppDataSignal {
        engine.data.subscribe(EngineItem.Peer.SendPaidMessageStars(id: id))
        |> map { fee in LoomAppDataUpdate(fee.map { .record(["value": .integer($0.value), "nanos": .integer($0.nanos)]) } ?? .null) }
        |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func starsRevenue(_ id: PeerId) -> AppDataSignal {
        let revenue = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
        return revenue.state |> map { state in
            withExtendedLifetime(revenue) {}
            guard let balances = state.stats?.balances else { return .emptyUpdate }
            return LoomAppDataUpdate(.record(["available": .integer(balances.availableBalance.amount.value),
                "current": .integer(balances.currentBalance.amount.value), "overall": .integer(balances.overallRevenue.amount.value),
                "withdrawEnabled": .bool(balances.withdrawEnabled), "nextWithdrawalAt": .optionalInt(balances.nextWithdrawalTimestamp)]))
        } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
    }
    func sendGiftOffer(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .sendGiftOffer(let inputPeerId, let inputSlug, let inputCurrency, let inputAmount, let inputDuration, let inputFee) = requestWrite.fields else { return }
        guard let id = Int64(inputPeerId).map(PeerId.init), let duration = Int32(exactly: inputDuration) else {
            return call.fail("invalid")
        }
        let currency: CurrencyAmount.Currency = inputCurrency == "TON" ? .ton : .stars
        if hooks.restrictGiftResaleToStars(), currency == .ton { return call.fail("failed") }
        let offer = CurrencyAmount(amount: StarsAmount(value: Int64(inputAmount), nanos: 0), currency: currency)
        call.waiveTimeout()
        _ = (engine.payments.sendStarGiftOffer(peerId: id, slug: inputSlug, amount: offer, duration: duration, allowPaidStars: inputFee.map(Int64.init))
        |> deliverOnMainQueue).startStandalone(next: { _ in call.reply(.null) }, error: { _ in call.fail("failed") }, completed: { call.reply(.null) })
    }
}
