import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSampleCreation: ClientCreation {
    static let contacts = [
        (person: ClientSample.user(2001, "Iris Vale", phone: "15550100151", username: "iris_vale_sample"), status: UserPresenceStatus.lastWeek(isHidden: false)),
        (person: ClientSample.user(2002, "Jonas Weber", phone: "15550100152"), status: .lastMonth(isHidden: false)),
    ]
    private static let refusing = id(6), registered = "155501001", firstMade: Int64 = 3001

    private let postbox: Postbox
    private let own: PeerId

    init(_ postbox: Postbox, own: PeerId) { (self.postbox, self.own) = (postbox, own) }

    private static func id(_ number: Int64, _ space: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId { PeerId(namespace: space, id: PeerId.Id._internalFromInt64Value(number)) }

    static func fill(_ transaction: Transaction, now: Int32) {
        transaction.updatePeersInternal(contacts.map(\.person.peer)) { $1 }
        transaction.updatePeerPresencesInternal(presences: Dictionary(uniqueKeysWithValues: contacts.map { ($0.person.peer.id, TelegramUserPresence(status: $0.status, lastActivity: now)) }), merge: { $1 })
        transaction.replaceContactPeerIds(transaction.getContactPeerIds().union(contacts.map(\.person.peer.id)))
        for contact in contacts { transaction.closeHistoryRange(peerId: contact.person.peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1) }
    }

    private func make<T>(_ work: @escaping (Transaction, Int32) -> T) -> Signal<T, ClientRefusal> {
        Signal<Void, NoError>.single(()) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { [postbox] in postbox.transaction { work($0, Int32(Date().timeIntervalSince1970)) } } |> castError(ClientRefusal.self)
    }

    private static func unused(_ space: PeerId.Namespace, _ transaction: Transaction) -> PeerId {
        var number = firstMade
        while transaction.getPeer(id(number, space)) != nil { number += 1 }
        return id(number, space)
    }

    private func start(_ id: PeerId, _ title: String, author: PeerId, _ now: Int32, _ transaction: Transaction) {
        let message = StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: now, flags: [], tags: [], globalTags: [], localTags: [],
                                   forwardInfo: nil, authorId: author, text: "", attributes: [], media: [TelegramMediaAction(action: .groupCreated(title: title))])
        ClientSample.keep([message], in: id, last: 1, transaction)
    }

    func group(_ title: String, _ people: [PeerId], timer: Int32?) -> Signal<ClientCreatedGroup, ClientRefusal> {
        let joining = people.filter { $0 != Self.refusing }
        guard !joining.isEmpty || people.isEmpty else { return .fail(.privacy) |> delay(0.3, queue: .mainQueue()) }
        return make { [self] transaction, now in
            let id = Self.unused(Namespaces.Peer.CloudGroup, transaction)
            let group = TelegramGroup(id: id, title: title, photo: [], participantCount: joining.count + 1, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: now, version: 1)
            transaction.updatePeersInternal([group]) { $1 }
            let members = [GroupParticipant.creator(id: own, rank: nil)] + joining.map { .member(id: $0, invitedBy: own, invitedAt: now, rank: nil) }
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in
                CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: members, version: 1)).withUpdatedAutoremoveTimeout(.known(timer.map { CachedPeerAutoremoveTimeout.Value(peerValue: $0) }))
            }
            start(id, title, author: own, now, transaction)
            return ClientCreatedGroup(id: id, refused: people.contains(Self.refusing) ? [transaction.getPeer(Self.refusing)].compactMap { $0 } : [])
        }
    }

    func channel(_ title: String, about: String?) -> Signal<PeerId, ClientRefusal> {
        make { [self] transaction, now in
            let id = Self.unused(Namespaces.Peer.CloudChannel, transaction), number = id.id._internalGetInt64Value()
            transaction.updatePeersInternal([ClientSampleChannels.channel(number, title, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.isCreator], rights: .internal_broadcastSpecific)]) { $1 }
            transaction.updatePeerCachedData(peerIds: [id]) { _, _ in
                CachedChannelData().withUpdatedAbout(about).withUpdatedParticipantsSummary(CachedChannelParticipantsSummary(memberCount: 1, adminCount: 1, bannedCount: 0, kickedCount: 0))
                    .withUpdatedExportedInvitation(ClientSampleChannels.invitation(String(number)))
            }
            start(id, title, author: id, now, transaction)
            return id
        }
    }

    func contact(_ contact: ClientNewContact) -> Signal<PeerId?, ClientRefusal> {
        make { transaction, now in
            let phone = contact.phone.filter(\.isNumber), known = transaction.getContactPeerIds().first { (transaction.getPeer($0) as? TelegramUser)?.phone == phone }
            if let known { return known }
            guard phone.hasPrefix(Self.registered), phone.count == Self.registered.count + 2, let number = Int64(phone.suffix(2)) else { return nil }
            let id = Self.id(2100 + number)
            let made = ClientSample.user(id.id._internalGetInt64Value(), "- -", phone: phone).peer.withUpdatedNames(firstName: contact.first, lastName: contact.last)
            transaction.updatePeersInternal([made]) { $1 }
            transaction.updatePeerPresencesInternal(presences: [id: TelegramUserPresence(status: .recently(isHidden: false), lastActivity: now - 600)], merge: { $1 })
            transaction.replaceContactPeerIds(transaction.getContactPeerIds().union([id]))
            transaction.closeHistoryRange(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
            return id
        }
    }
}
