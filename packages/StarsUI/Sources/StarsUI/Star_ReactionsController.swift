import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramEngineBackend
import TelegramTheme

public final class PaidReactionTarget: LoomBoundLibrary, LoomPageBackend {
    private let environment: LoomUIEnvironment, images: any LoomPeerAvatarSource
    private let message: EngineMessage?
    private let stream: EnginePeer?
    private let leaders: [GroupCallMessagesContext.TopStarsItem]
    private let react: ((Int) -> Void)?
    private weak var context: (any AccountContextProtocol)?
    private var sent = false
    public private(set) var peer: Peer?
    let maximum: Int

    public init?(_ arguments: LoomScreenArguments) {
        let message = arguments.native("message", as: Message.self).map { EngineMessage($0) }
        let live: (EnginePeer, [GroupCallMessagesContext.TopStarsItem], (Int) -> Void)? = arguments.native("live")
        guard let context = arguments.context, (message == nil) != (live == nil), let provider = context as? LoomUIContextProviding,
              let environment = InputDataUIHooks.shared.loomEnvironment(arguments.native("presentation") ?? theme) else { return nil }
        (self.context, self.environment) = (context, environment)
        images = LoomPeerAvatars.make(account: context.account, fallback: provider.loomImages, placeholderFont: { .avatar($0.width == 50 ? 18 : 13) })
        maximum = max(1, Int(context.appConfiguration.getGeneralValue("stars_paid_reaction_amount_max", orElse: 1)))
        self.message = message
        stream = live?.0
        leaders = live?.1 ?? []
        react = live?.2
        peer = live?.0._asPeer() ?? message.flatMap { $0.peers[$0.id.peerId] }
    }

    private func send(_ amount: Int, privacy: TelegramPaidReactionPrivacy, origin: String, call: LoomCall) {
        guard !sent, let context, (1...maximum).contains(amount) else { return }
        sent = true
        guard let message else {
            react?(amount)
            return
        }
        let view = call.origin as? LoomView
        let rect = view.flatMap { view in view.element(id: origin).map { view.convert(view.rect(of: $0), to: nil) } }
        context.reactions.sendStarsReaction(message.id, count: amount, privacy: privacy, fromRect: rect)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .paidReactions, let context else { return nil }
        typealias Item = TelegramEngine.EngineData.Item
        typealias Leader = (id: PeerId?, amount: Int64, mine: Bool, anonymous: Bool)
        let engine = context.engine, me = context.peerId
        let messages = message.map { engine.data.subscribe(Item.Messages.Message(id: $0.id)) } ?? .single(nil)
        let records = messages |> mapToSignal { [message, stream, leaders] current -> Signal<(EnginePeer?, [Leader], [PeerId: EnginePeer?]), NoError> in
            let message = current ?? message, target = message.flatMap { $0.peers[$0.id.peerId].map(EnginePeer.init) } ?? stream
            let top: [Leader] = message.map { ($0._asMessage().reactionsAttribute?.topPeers ?? []).map { ($0.peerId, Int64($0.count), $0.isMy, $0.isAnonymous) } }
                ?? leaders.map { ($0.peerId, $0.amount, $0.isMy, $0.isAnonymous) }
            return engine.data.get(EngineDataMap(Set(top.compactMap(\.id)).union([me]).map(Item.Peer.Peer.init(id:)))) |> map { (target, top, $0) }
        }
        return (records |> deliverOnMainQueue).start(next: { [weak self] target, top, peers in
            self?.peer = target?._asPeer()
            func person(_ peer: EnginePeer?) -> Value { peer.map { LoomAppDataAccountBackend.peerName($0, avatar: $0.id.avatarName) } ?? .null }
            let rows = top.map { leader -> Value in
                ["peer": person(leader.id.flatMap { peers[$0] ?? nil }), "amount": .integer(leader.amount), "mine": .bool(leader.mine), "anonymous": .bool(leader.anonymous)]
            }
            emit(LoomAppDataUpdate(["ready": true, "target": person(target), "own": person(peers[me] ?? nil), "leaders": .list(rows)],
                                   native: peers.values.compactMap { $0?._asPeer() }))
        }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        func privacy(_ key: String?) -> TelegramPaidReactionPrivacy {
            key.flatMap { PeerId(loomArgument: .string($0)) }.map { $0 == context?.peerId ? .default : .peer($0) } ?? .anonymous
        }
        switch action.fields {
        case let .sendPaidReaction(amount, key, origin): send(amount, privacy: privacy(key), origin: origin, call: call)
        case let .reactionPrivacy(key):
            if let context, let message { _ = context.engine.messages.updateStarsReactionPrivacy(id: message.id, privacy: privacy(key)).startStandalone() }
        default: return false
        }
        return true
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        (screen.environment, screen.images) = (environment, images)
        screen.state.merge(["live": .bool(stream != nil), "maximum": .int(maximum)]) { $1 }
    }

    public func attach(_ screen: LoomScreenController) {
        context?.reactions.forceSendStarReactions?()
        context?.starsContext.load(force: true)
    }
}
