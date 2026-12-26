import Foundation
import FoundationUtils
import Localization
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore

final class LoomAppDataCommunityEditStore {
    struct Upload: Equatable { var progress: Double, image: String? }
    private var uploads: [PeerId: ValuePromise<Upload?>] = [:]
    let tasks = DisposableDict<String>()
    var latestLinks: [PeerId: [PeerId]] = [:]
    deinit { tasks.dispose() }
    func uploadSignal(for id: PeerId) -> Signal<Upload?, NoError> { promise(for: id).get() }
    func setUpload(for id: PeerId, _ value: Upload?) { promise(for: id).set(value) }
    private func promise(for id: PeerId) -> ValuePromise<Upload?> {
        if let existing = uploads[id] { return existing }
        let p = ValuePromise<Upload?>(nil, ignoreRepeated: true)
        uploads[id] = p
        return p
    }
}

extension LoomAppDataAccountBackend {
    private static func communityMemberCount(_ cachedData: CachedPeerData?) -> Int32? {
        if let channel = cachedData as? CachedChannelData { return channel.participantsSummary.memberCount }
        if let group = cachedData as? CachedGroupData, let participants = group.participants { return Int32(participants.participants.count) }
        return nil
    }

    private func communityMessages(_ peerId: PeerId) -> Signal<[Message], NoError> {
        let ignored = Set(Namespaces.Message.allNonRegular).union(Namespaces.Message.allEphemeral)
        return engine.account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(ignored), orderStatistics: []) |> map { view, _, _ in
            guard let last = view.entries.last?.message else { return [] }
            guard let group = last.groupingKey else { return [last] }
            return view.entries.map(\.message).filter { $0.groupingKey == group }
        }
    }

    private func communityLinkedData<Extra>(_ communityId: PeerId, everyMemberCount: Bool, emptyExtra: Extra, extra: @escaping ([PeerId]) -> Signal<Extra, NoError>) -> Signal<(TelegramCommunity?, CachedCommunityData?, [PeerId: EnginePeer], [PeerId: Int32], Extra), NoError> {
        engine.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
        let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: communityId))
        let cached = engine.data.subscribe(EngineItem.Peer.CachedData(id: communityId)) |> map { $0 as? CachedCommunityData }
        let linked = cached |> map { $0?.linkedPeers.map(\.peerId) ?? [] } |> distinctUntilChanged |> mapToSignal { [engine] ids -> Signal<([PeerId: EnginePeer], [PeerId: Int32], Extra), NoError> in
            guard !ids.isEmpty else { return .single(([:], [:], emptyExtra)) }
            if everyMemberCount { ids.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) } }
            let peers = engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.Peer.init)))
            let data = engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.CachedData.init)))
            return combineLatest(peers, data, extra(ids)) |> map { p, d, ex in
                (p.compactMapValues { $0 }, d.compactMapValues { Self.communityMemberCount($0) }, ex)
            }
        }
        let requests = CommunityMemberCountRequests()
        return combineLatest(peer, cached, linked) |> beforeNext { [engine] _, data, linked in
            guard !everyMemberCount else { return }
            requests.next(data, peers: linked.0).forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
        } |> map { peer, data, linked in
            let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
            return (community, data, linked.0, linked.1, linked.2)
        }
    }

    func communityView(_ id: PeerId) -> AppDataSignal {
        let previewFn = hooks.communityPreview, clock = { [weak context = hooks.context] in context?.timeDifference ?? 0 }, store = communityEditStore
        let engine = engine
        let signal = communityLinkedData(id, everyMemberCount: false, emptyExtra: [PeerId: ([Message], EnginePeerReadCounters)]()) { [weak self] ids in
            guard let self else { return .single([:]) }
            return combineLatest(ids.map { pid in
                combineLatest(self.communityMessages(pid), engine.data.subscribe(EngineItem.Messages.PeerReadCounters(id: pid)))
            }) |> map { Dictionary(zip(ids, $0), uniquingKeysWith: { first, _ in first }) }
        }
        return signal |> deliverOnMainQueue |> map { community, cached, peers, memberCounts, previews in
            store.latestLinks[id] = cached?.linkedPeers.map(\.peerId) ?? []
            let chats: [Value] = (cached?.linkedPeers ?? []).map { link in
                guard let peer = peers[link.peerId] else { return .null }
                let preview = previews[link.peerId], messages = preview?.0 ?? []
                let timestamp = messages.first?.timestamp
                let date = timestamp.map { DateUtils.string(forMessageListDate: Int32(clamping: Int64(Double($0) - clock()))) ?? "" }
                var participation: Int32?
                if case let .channel(channel) = peer { participation = channel.participationStatus.rawValue }
                let botWebApp: Bool? = if case let .user(u) = peer { u.botInfo?.flags.contains(.hasWebApp) } else { nil }
                let title = PeerDisplayRule.named(peer._asPeer())
                let best = messages.first(where: { !$0.text.isEmpty }) ?? messages.first
                return [
                    "id": .peerKey(peer.id), "title": .string(title), "participation": .optionalInt(participation),
                    "botHasWebApp": botWebApp.map(Value.bool) ?? .null, "addressName": .optionalString(peer.addressName),
                    "canViewHistory": .bool(link.canViewHistory), "visible": link.visible.map(Value.bool) ?? .null,
                    "members": .optionalInt(memberCounts[peer.id]), "preview": best.map { previewFn($0, messages.count, peer) } ?? .null,
                    "timestamp": .optionalInt(timestamp), "date": .optionalString(date),
                    "unread": .optionalInt(preview?.1.count), "markedUnread": preview.map { .bool($0.1.markedUnread) } ?? .null,
                    "muted": preview.map { .bool($0.1.isMuted) } ?? .null,
                ]
            }
            let value: Value = [
                "title": .optionalString(community?.title), "admin": community.map { .bool($0.hasPermission(.manageLinkedPeers)) } ?? .null,
                "collapsed": community?.collapsedInDialogs.map(Value.bool) ?? .null, "pending": .optionalInt(cached?.pendingRequests),
                "chats": .list(chats),
            ]
            return LoomAppDataUpdate(value, native: peers.values.map { $0._asPeer() })
        }
    }

    func communityEdit(_ id: PeerId) -> AppDataSignal {
        let store = communityEditStore
        let records = LoomAppDataRecords(accountPeerId: engine.account.peerId, entityRecords: hooks.entityRecords)
        let data = communityLinkedData(id, everyMemberCount: true, emptyExtra: ()) { _ in .single(()) }
        let config = engine.data.subscribe(EngineItem.Configuration.App())
        return combineLatest(data, store.uploadSignal(for: id), config) |> deliverOnMainQueue |> map { data, upload, config in
            let (community, cached, peers, memberCounts, _) = data
            store.latestLinks[id] = cached?.linkedPeers.map(\.peerId) ?? []
            let limit = (config.data?["community_peers_limit"] as? Double).map(Int.init) ?? 100
            let value: Value = [
                "community": community.map { c -> Value in [
                    "id": .peerKey(c.id), "title": .string(c.title), "photoCount": .int(c.photo.count),
                    "adminRights": .optionalInt(c.adminRights?.rights.rawValue), "isCreator": .bool(c.flags.contains(.isCreator)),
                    "banManageLinkedPeers": (c.defaultBannedRights?.flags.contains(.banManageLinkedPeers)).map(Value.bool) ?? .null,
                ] } ?? .null,
                "cached": cached.map { d -> Value in [
                    "adminsCount": .optionalInt(d.adminsCount), "pendingRequests": .optionalInt(d.pendingRequests), "kickedCount": .optionalInt(d.kickedCount),
                    "links": .list(d.linkedPeers.compactMap { link in
                        guard let peer = peers[link.peerId] else { return nil }
                        return records.namedPeer(peer, id: peer.id.toInt64(), fields: [
                            "visible": link.visible.map(Value.bool) ?? .null, "memberCount": .optionalInt(memberCounts[peer.id]),
                        ])
                    }),
                ] } ?? .null,
                "upload": upload.map { ["progress": .double($0.progress), "image": .optionalString($0.image)] } ?? .null,
                "limit": .int(limit), "localizationRevision": .int(ObjectIdentifier(appCurrentLanguage).hashValue),
            ]
            return LoomAppDataUpdate(value, native: peers.values.map { $0._asPeer() } + [community].compactMap { $0 })
        }
    }

    func setCommunityCollapsed(_ id: PeerId, collapsed: Bool, _ call: LoomCall) {
        complete(call, engine.peers.toggleCommunityCollapsedInDialogs(communityId: id, collapsed: collapsed))
    }

    func setCommunityLink(_ id: PeerId, peerId: PeerId, visible: Bool?, _ call: LoomCall) {
        let action: CommunityPeerLinkAction = visible.map { .link(visible: $0) } ?? .unlink
        let engine = engine
        complete(call, engine.peers.toggleCommunityPeerLink(communityId: id, peerId: peerId, action: action) |> afterCompleted {
            engine.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
        })
    }

    func saveCommunity(_ id: PeerId, title: String?, adminsOnly: Bool?, _ call: LoomCall) {
        let engine = engine
        let signal = engine.data.get(EngineItem.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<Bool, NoError> in
            guard case let .community(community)? = peer else { return .single(false) }
            let titleResult: Signal<Bool, NoError> = if let title, title != community.title {
                ((engine.peers.updatePeerTitle(peerId: id, title: title) |> mapToSignal { _ in Signal<Bool, UpdatePeerTitleError>.complete() } |> then(.single(true))) |> `catch` { _ in .single(false) })
            } else { .single(true) }
            return titleResult |> mapToSignal { success -> Signal<Bool, NoError> in
                guard success, let adminsOnly else { return .single(success) }
                var flags = community.defaultBannedRights?.flags ?? []
                if adminsOnly { flags.insert(.banManageLinkedPeers) } else { flags.remove(.banManageLinkedPeers) }
                let rights = TelegramChatBannedRights(flags: flags, untilDate: community.defaultBannedRights?.untilDate ?? Int32.max)
                let confirmed = engine.data.get(EngineItem.Peer.Peer(id: id)) |> map { updated in
                    guard case let .community(value)? = updated else { return false }
                    return (value.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true) == adminsOnly
                }
                return (engine.peers.updateDefaultChannelMemberBannedRights(peerId: id, rights: rights) |> map { (_: Never) -> Bool in }) |> then(confirmed)
            }
        }
        call.onCancel((signal |> deliverOnMainQueue).start(next: { ok in if ok { call.reply() } else { call.fail("failed") } }).dispose)
    }

    func deleteCommunity(_ id: PeerId, _ call: LoomCall) {
        let engine = engine
        let signal = engine.data.get(EngineItem.Peer.Peer(id: id)) |> castError(DeleteChannelError.self) |> mapToSignal { peer -> Signal<Void, DeleteChannelError> in
            guard case let .community(c)? = peer, c.flags.contains(.isCreator) else { return .fail(.generic) }
            return engine.peers.deleteChannel(peerId: id) |> afterCompleted { _ = engine.peers.joinedCommunities().start() }
        }
        complete(call, signal)
    }

    func pickCommunityChatAction(_ id: PeerId, title: String, event: String, _ call: LoomCall) {
        let excluded = communityEditStore.latestLinks[id] ?? []
        communityEditStore.tasks.set(hooks.pickCommunityChat(title, excluded, event, call), forKey: "picker:\(id.toInt64())")
    }

    func pickCommunityPhotoAction(_ id: PeerId, event: String, _ call: LoomCall) {
        let store = communityEditStore, key = "photo:\(id.toInt64())"
        let disposable = hooks.pickPeerPhoto(id, call, { progress, image in
            store.setUpload(for: id, .init(progress: progress, image: image))
        }, {
            store.setUpload(for: id, nil)
        }, {
            store.setUpload(for: id, nil)
            call.send(event, [])
        })
        store.tasks.set(disposable, forKey: key)
    }

    func cancelCommunityPhotoAction(_ id: PeerId) {
        communityEditStore.tasks.set(nil, forKey: "photo:\(id.toInt64())")
        communityEditStore.setUpload(for: id, nil)
    }
}
