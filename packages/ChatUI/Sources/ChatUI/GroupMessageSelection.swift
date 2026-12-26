import AppAnalytics
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public final class GroupMessageSelection: LoomScreenLibrary, LoomPageBackend {
    private typealias Item = TelegramEngine.EngineData.Item
    private let context: any AccountContextProtocol
    private let channel: TelegramChannel
    private let messageIds: [MessageId]
    private let allPeers: Set<PeerId>
    let analyticsOrigin: AnalyticsContext

    init(account: any AccountContextProtocol, channel: TelegramChannel, messages: [Message], allPeers: Set<PeerId>, analyticsContext: AnalyticsContext?) {
        self.context = account
        self.channel = channel
        self.messageIds = messages.map(\.id)
        self.allPeers = allPeers

        let inherited = messages.contains(where: { $0.containsSecretMedia }) ? Analytics.shared.unresolvedContext() : (analyticsContext ?? Analytics.shared.unresolvedContext())
        let origin = Analytics.shared.captureContext(engine: account.engine, peerId: channel.id, inherited: inherited)
        let linked = [channel.linkedCommunityId, channel.linkedMonoforumId].compactMap { $0 }
        let restricted = messages.reduce(origin) { current, message in
            let next = current.restricting(peerId: message.id.peerId)
            return message.author.map { next.restricting(peerId: $0.id) } ?? next
        }
        self.analyticsOrigin = allPeers.union(linked).reduce(restricted) { $0.restricting(peerId: $1) }
    }

    private var communityTarget: (PeerId, PeerId)? {
        guard case .group = channel.info, let community = channel.linkedCommunityId, allPeers.count == 1, let member = allPeers.first else { return nil }
        return (community, member)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.handler == .moderation else { return nil }
        let origin = self.origin(nil, [])
        let held = origin.beginPresentation()
        defer { withExtendedLifetime(held) {} }
        if read.operation == .messageModeration {
            emit(LoomAppDataUpdate([
                "ready": true, "messageCount": .int(messageIds.count),
                "groupTitle": .string(channel.title), "peerIds": .list(allPeers.map(Value.peerKey)),
                "canBan": .bool(channel.hasPermission(.banMembers)), "canDeleteReactions": .bool(channel.hasPermission(.deleteAllMessages)),
                "forum": .bool(channel.flags.contains(.isForum)), "defaultBanMask": channel.defaultBannedRights.map { .int(Int($0.flags.rawValue)) } ?? .null
            ]))
            return {}
        }
        guard let (group, member) = communityTarget else { return {} }
        let changes = combineLatest(context.engine.data.subscribe(Item.Peer.Peer(id: group)),
                                    context.engine.peers.communityParticipantJoinedChats(communityId: group, participantId: member))
        |> mapToSignal { [self] peer, chats -> Signal<Value, NoError> in
            let ids = chats.creatorChatIds
            let scope = self.origin(nil, [peer?.id].compactMap { $0 } + ids + chats.joinedChatIds + Array(chats.peers.keys) + chats.peers.values.map { $0.id })
            let active = scope.beginPresentation()
            defer { withExtendedLifetime(active) {} }
            let canBan: Bool
            if case let .community(community) = peer { canBan = community.hasPermission(.banUsers) } else { canBan = false }
            let counts: Signal<[PeerId: Int?], NoError> = ids.isEmpty ? .single([:]) :
                context.engine.data.subscribe(EngineDataMap(ids.map { Item.Peer.ParticipantCount(id: $0) }))
            return scope.preservingPresentation(counts |> map { counts in
                var entries: LoomRecord = [:]
                for key in ids {
                    guard let chat = chats.peers[key] else { continue }
                    entries[Value.peerKey(key).text] = ["title": .string(chat._asPeer().displayTitle), "members": (counts[key] ?? nil).map(Value.int) ?? .null]
                }
                return ["canBan": .bool(canBan), "joinedIds": .list(chats.joinedChatIds.map(Value.peerKey)),
                        "creatorIds": .list(ids.map(Value.peerKey)), "chats": .record(entries)]
            })
        }
        return origin.preservingPresentation(changes |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .moderate(selection) = action.fields else { return false }
        call.send("applied", [moderate(selection)])
        return true
    }

    private func moderate(_ selection: LoomRecord) -> Value {
        guard LockdownMode.effectiveRule(for: .destructiveActions, scope: .extended) != .never else { return "blocked" }
        func ids(_ key: String) -> Set<PeerId> {
            Set((selection[key]?.asList ?? []).compactMap(PeerId.init(loomArgument:)))
        }
        let group = channel.isMonoForum ? channel.linkedMonoforumId ?? channel.id : channel.id
        let community = selection["community"]?.isTruthy == true ? communityTarget : nil
        let origin = self.origin(group, Array(allPeers.union(ids("creatorIds"))) + [community?.0].compactMap { $0 })
        let held = origin.beginPresentation()
        defer { withExtendedLifetime(held) {} }
        var work: [Signal<Void, NoError>] = []
        if channel.hasPermission(.banMembers) {
            let manager = context.peerChannelMemberCategoriesContextsManager
            let flags: TelegramChatBannedRightsFlags = selection["banFully"]?.isTruthy == true ? [.banReadMessages] :
                TelegramChatBannedRightsFlags(rawValue: Int32(truncatingIfNeeded: selection["bans"]?.asInt ?? 0))
            work += allPeers.intersection(ids("ban")).map { manager.updateMemberBannedRights(peerId: group, memberId: $0, bannedRights: .init(flags: flags, untilDate: Int32.max)) }
        }
        if selection["delete"]?.isTruthy == true, !messageIds.isEmpty {
            work.append(context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone))
            Analytics.shared.send(AnalyticsEvents.chatMessageDelete(count: AnalyticsValues.Count(bucketing: messageIds.count), forEveryone: true))
        }
        if selection["spam"]?.isTruthy == true, !messageIds.isEmpty {
            work.append(context.engine.peers.reportPeerMessages(messageIds: messageIds, reason: .spam, message: ""))
        }
        for author in allPeers.intersection(ids("history")) {
            work.append(context.engine.messages.clearAuthorHistory(peerId: channel.id, memberId: author))
        }
        if channel.hasPermission(.deleteAllMessages) {
            for author in allPeers.intersection(ids("reactions")) {
                work.append(context.engine.messages.deleteAllReactionsWithAuthor(peerId: group, authorId: author) |> map { _ in () })
            }
        }
        if let (id, member) = community {
            work.append(context.engine.peers.toggleCommunityParticipantBanned(communityId: id, participantId: member, banned: true) |> `catch` { _ in .complete() })
        }
        for signal in work { _ = origin.preservingPresentation(signal).start() }
        return work.isEmpty ? "cancelled" : "applied"
    }

    private func origin(_ peer: PeerId?, _ ids: [PeerId]) -> AnalyticsContext {
        let base = peer.map { Analytics.shared.captureContext(engine: context.engine, peerId: $0, inherited: analyticsOrigin) } ?? analyticsOrigin
        let scope = ids.reduce(base) { $0.restricting(peerId: $1) }
        if scope.isExcluded { analyticsOrigin.scope?.exclude() }
        return scope
    }
}
