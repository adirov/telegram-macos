import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientRefusal: Error, Equatable {
    case privacy, limit, unknown
    case message(String)

    init(_ error: CreateGroupError) {
        switch error {
        case .privacy: self = .privacy
        case .tooMuchJoined: self = .limit
        case let .serverProvided(text): self = .message(text)
        case .generic, .restricted: self = .unknown
        }
    }

    init(_ error: CreateChannelError) {
        switch error {
        case .tooMuchJoined: self = .limit
        case let .serverProvided(text): self = .message(text)
        case .generic, .restricted: self = .unknown
        }
    }

    func answer(limit: Value = "limit") -> Value {
        switch self {
        case .privacy: return "privacy"
        case .limit: return limit
        case .unknown: return "failed"
        case let .message(text): return ["message": .string(text)]
        }
    }
}

struct ClientCreatedGroup {
    let id: PeerId
    let refused: [Peer]
}

struct ClientNewContact {
    let first: String
    let last: String
    let phone: String
    let note: String
}

protocol ClientCreation: AnyObject {
    func group(_ title: String, _ people: [PeerId], timer: Int32?) -> Signal<ClientCreatedGroup, ClientRefusal>
    func channel(_ title: String, about: String?) -> Signal<PeerId, ClientRefusal>
    func contact(_ contact: ClientNewContact) -> Signal<PeerId?, ClientRefusal>
}

final class ClientEngineCreation: ClientCreation {
    private let engine: TelegramEngine

    init(_ engine: TelegramEngine) { self.engine = engine }

    func group(_ title: String, _ people: [PeerId], timer: Int32?) -> Signal<ClientCreatedGroup, ClientRefusal> {
        engine.peers.createGroup(title: title, peerIds: people, ttlPeriod: timer) |> mapError { ClientRefusal($0) } |> mapToSignal { made in
            made.map { .single(ClientCreatedGroup(id: $0.peerId, refused: $0.result.forbiddenPeers.map { $0.peer._asPeer() })) } ?? .fail(.unknown)
        }
    }

    func channel(_ title: String, about: String?) -> Signal<PeerId, ClientRefusal> { engine.peers.createChannel(title: title, description: about) |> mapError { ClientRefusal($0) } }

    func contact(_ contact: ClientNewContact) -> Signal<PeerId?, ClientRefusal> {
        engine.contacts.importContact(firstName: contact.first, lastName: contact.last, phoneNumber: contact.phone, noteText: contact.note, noteEntities: []) |> castError(ClientRefusal.self)
    }
}
