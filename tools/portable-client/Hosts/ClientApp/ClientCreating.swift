import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientCreating {
    private let account: Account
    private let labels: ClientLabels
    private let creation: ClientCreation
    private let timer: Signal<Int32?, NoError>
    private var refused: [PeerId: [Peer]] = [:]

    init(_ account: Account, labels: ClientLabels, creation: ClientCreation, timer: Signal<Int32?, NoError>) { (self.account, self.labels, self.creation, self.timer) = (account, labels, creation, timer) }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case let .publicChannels(required): return .single(["ready": true, "requiresUsername": .bool(required), "channels": []])
        case .privacyTimer: return timer |> map { ["available": .bool($0 != nil), "timeout": .int(Int($0 ?? 0))] }
        case let .names(ids):
            let all = [account.peerId] + Self.peers(ids)
            return account.postbox.transaction { transaction in .list(all.compactMap(transaction.getPeer).map(Self.named)) }
        default: return nil
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .createGroup(title, ids, timer, _, _, _):
            answer(creation.group(title, Self.peers(ids), timer: timer.asInt.map { Int32(clamping: $0) }), call, limit: ["message": .string(labels.text("Create.ChannelsTooMuch"))]) { [weak self] made in
                self?.refused[made.id] = made.refused
                return Self.key(made.id)
            }
        case let .createChannel(title, about, _): answer(creation.channel(title, about: about.isEmpty ? nil : about), call) { Self.key($0) }
        case let .importContact(first, last, phone, note, _): answer(creation.contact(ClientNewContact(first: first, last: last, phone: phone, note: note)), call) { $0.map(Self.key) ?? .null }
        default: return false
        }
        return true
    }

    func takeRefused(_ id: PeerId) -> [Peer] { refused.removeValue(forKey: id) ?? [] }

    private func answer<T>(_ work: Signal<T, ClientRefusal>, _ call: LoomCall, limit: Value = "limit", _ value: @escaping (T) -> Value) {
        call.waiveTimeout()
        let working = (work |> take(1) |> deliverOnMainQueue).start(next: { call.reply(value($0)) }, error: { call.fail($0.answer(limit: limit)) }, completed: { call.fail("failed") })
        call.onCancel { working.dispose() }
    }

    static func key(_ id: PeerId) -> Value { .string(String(id.toInt64())) }

    static func peers(_ ids: [Value]) -> [PeerId] { ids.compactMap { $0.asString.flatMap { Int64($0) }.map { PeerId($0) } } }

    private static func named(_ peer: Peer) -> Value {
        func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
        let user = peer as? TelegramUser
        return ["id": key(peer.id), "user": ["firstName": text(user?.firstName), "lastName": text(user?.lastName), "phone": text(user?.phone)]]
    }
}
