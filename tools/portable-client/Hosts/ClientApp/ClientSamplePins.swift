import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static func fillPins(_ transaction: Transaction) {
        let review = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7)), mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        var ids = [Int32(41), 96, 205].map { MessageId(peerId: review, namespace: Namespaces.Message.Cloud, id: $0) }
        transaction.withAllMessages(peerId: mira, namespace: Namespaces.Message.Cloud) { message in
            guard message.media.contains(where: { $0 is TelegramMediaImage }) else { return true }
            ids.append(message.id)
            return false
        }
        ids.forEach { pin($0, true, transaction) }
    }

    static func pin(_ ids: [MessageId], _ active: Bool, _ postbox: Postbox) -> Signal<Void, NoError> {
        postbox.transaction { transaction in ids.forEach { pin($0, active, transaction) } }
    }

    private static func pin(_ id: MessageId, _ active: Bool, _ transaction: Transaction) {
        let thread = transaction.getMessage(id)?.threadId
        transaction.updateMessage(id) { message in
            let tags = active ? message.tags.union(.pinned) : message.tags.subtracting(.pinned)
            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp,
                                        flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init),
                                        authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media))
        }
        for thread in Set([nil, thread]) { transaction.closeHistoryRange(peerId: id.peerId, threadId: thread, namespace: id.namespace, space: .tag(.pinned), range: 1 ... Int32.max - 1) }
    }
}
