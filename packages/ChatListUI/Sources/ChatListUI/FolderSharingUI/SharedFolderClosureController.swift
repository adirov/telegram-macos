import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public final class SharedFolderBinding: LoomBoundLibrary, LoomPageBackend {
    private typealias Item = TelegramEngine.EngineData.Item
    let content: JoinCloudFolderMode
    private let peers: [PeerId]
    private let changes: ValuePromise<[ExportedChatFolderLink]>
    private let environment: FolderSharingUIEnvironment
    private var links: [ExportedChatFolderLink] {
        didSet { changes.set(links) }
    }

    private let context: any AccountContextProtocol

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let content: JoinCloudFolderMode = arguments.native("content"),
              let environment = arguments.native("environment") ?? (context as? FolderSharingUIEnvironment) else { return nil }
        (self.context, self.content, self.environment) = (context, content, environment)
        peers = content.peers.map(\.id)
        links = content.inviteLinks ?? []
        changes = ValuePromise(links, ignoreRepeated: true)
    }

    func link(_ id: String) -> ExportedChatFolderLink? {
        links.first { $0.slug == id }
    }

    func change(_ old: String?, _ replacement: ExportedChatFolderLink?) {
        if let old, let index = links.firstIndex(where: { $0.slug == old }) {
            links.replaceSubrange(index...index, with: [replacement].compactMap { $0 })
        } else if old == nil, let replacement {
            links.append(replacement)
        }
    }

    func limits(_ deleting: [String]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        guard case let .sharedLinks(filter, _) = content else { return .never() }
        return environment.sharingLimits(current: filter, links: links.filter { !deleting.contains($0.slug) })
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if read.operation == .invitations {
            return changes.get().start(next: { links in
                emit(LoomAppDataUpdate(.list(links.map { link in
                    ["id": .string(link.slug), "title": .string(link.title), "url": .string(link.link), "peerCount": .int(link.peerIds.count), "revoked": .bool(link.isRevoked)]
                })))
            }).dispose
        }
        guard read.operation == .folderCounts else { return nil }
        return (context.engine.data.get(EngineDataMap(peers.map { Item.Peer.ParticipantCount(id: $0) })) |> deliverOnMainQueue).start(next: { counts in
            emit(LoomAppDataUpdate(.record(counts.reduce(into: [:]) { $0[String($1.key.toInt64())] = $1.value.map(Value.int) })))
        }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .dismissUpdates(nil):
            guard case let .joinChats(updates, _, _) = content else { break }
            _ = context.engine.peers.hideChatFolderUpdates(folderId: updates.folderId).startStandalone()
        case let .leaveFolder(ids):
            guard case let .remove(filter, _, _) = content else { break }
            let selected = Set(ids.compactMap(PeerId.init(loomArgument:)))
            _ = context.engine.peers.leaveChatFolder(folderId: filter.id, removePeerIds: peers.filter(selected.contains)).startStandalone()
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .joinFolderInvite(ids): join(Set(ids.compactMap(PeerId.init(loomArgument:))), call)
        case let .exportLink(deleting): export(deleting.compactMap(\.asString), call)
        case let .removeLink(slug):
            guard case let .sharedLinks(.filter(id, _, _, _), _) = content, let link = link(slug) else { call.fail("generic"); break }
            let request = context.engine.peers.deleteChatFolderLink(filterId: id, link: link) |> map { (_: Never) -> Void in } |> then(.single(()))
            call.complete(request, value: { [self] in
                change(slug, nil)
                return .null
            }, error: { _ in "generic" })
        default: return false
        }
        return true
    }

    private func join(_ selected: Set<PeerId>, _ call: LoomCall) {
        let ids = peers.filter(selected.contains), engine = context.engine.peers
        func failure(_ error: JoinChatFolderLinkError) -> Value {
            switch error {
            case .dialogFilterLimitExceeded: "folders"
            case .sharedFolderLimitExceeded: "sharedFolders"
            case .tooManyChannels: "inactiveChannels"
            case .tooManyChannelsInAccount: "channels"
            case .generic: "generic"
            }
        }
        switch content {
        case let .join(slug, _):
            call.complete(engine.joinChatFolderLink(slug: slug, peerIds: ids), value: {
                ["folderId": .int(Int($0.folderId)), "name": .string($0.title.text), "joinedCount": .int($0.newChatCount)]
            }, error: failure)
        case let .joinChats(updates, _, filter):
            let request = engine.joinAvailableChatsInFolder(updates: updates, peerIds: ids) |> map { (_: Never) -> Void in } |> then(.single(()))
            call.complete(request, value: {
                ["folderId": .null, "name": filter.data == nil ? .null : .string(filter.title), "joinedCount": .int(ids.count)]
            }, error: failure)
        default: call.fail("generic")
        }
    }

    private func export(_ deleting: [String], _ call: LoomCall) {
        guard case let .sharedLinks(.filter(id, _, _, data), _) = content else { return call.fail("generic") }
        let ids = data.includePeers.peers, engine = context.engine
        let request = combineLatest(engine.data.get(EngineDataList(ids.map(Item.Peer.Peer.init(id:)))), limits(deleting)) |> take(1) |> deliverOnMainQueue |> castError(String.self)
        |> mapToSignal { peers, limits -> Signal<ExportedChatFolderLink?, String> in
            guard peers.contains(where: { $0.map { peerCanBeSharedInFolder($0._asPeer()) } == true }) else { return .single(nil) }
            if limits.limitFilters { return .fail("sharedFolders") }
            if limits.limitInvites { return .fail("sharedInvites") }
            return engine.peers.exportChatFolder(filterId: id, title: "", peerIds: ids) |> map { Optional($0) } |> mapError { error -> String in
                switch error {
                case .limitExceeded: "sharedInvites"
                case .sharedFolderLimitExceeded: "sharedFolders"
                case .tooManyChannels: "inactiveChannels"
                case .tooManyChannelsInAccount: "channels"
                case .someUserTooManyChannels: "someUserTooManyChannels"
                case .generic: "generic"
                }
            }
        }
        call.complete(request, value: { [self] link in
            guard let link else { return .null }
            change(nil, link)
            return .string(link.slug)
        }, error: Value.string)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update(content.peers)
        screen.images = avatars
        let mode: String
        var filter: ChatListFilter?
        switch content {
        case .join: mode = "join"
        case .joinChats: mode = "updates"
        case let .remove(value, _, _): mode = "remove"; filter = value
        case let .sharedLinks(value, _): mode = "links"; filter = value
        }
        let joined = content.alreadyMemberPeerIds
        screen.state["folder"] = [
            "mode": .string(mode), "name": filter != nil && filter?.data == nil ? .null : .string(content.title),
            "localFilterId": content.localFilterId.map { .int(Int($0)) } ?? .null,
            "hasSharedLinks": .bool(filter?.data?.hasSharedLinks == true),
            "defaultSelection": content.initialSelection.map { .list($0.map { .string(String($0.toInt64())) }) } ?? .null,
            "nameEmoji": .list(content.titleEntities.compactMap { entity -> Value? in
                guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
                return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(fileId))]
            }),
            "peers": .list(content.peers.map { peer in
                ["id": .string(String(peer.id.toInt64())), "title": .string(peer.displayTitle),
                 "joined": .bool(joined.contains(peer.id)), "isChannel": .bool(peer.isChannel), "isForum": .bool(peer.isForum)]
            })
        ]
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self] value in
            guard let self, let args = value.asList, args.count == 2 else { return }
            switch args[0].text {
            case "navigate":
                if let id = args[1].asInt.flatMap(Int32.init(exactly:)) { environment.navigateToFilter(id) }
            case "limit":
                switch args[1].text {
                case "folders": AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
                case "sharedFolders": AppActions.perform(.featureShowPremiumLimit, context, (.sharedFolders, nil))
                case "sharedInvites": AppActions.perform(.featureShowPremiumLimit, context, (.sharedInvites, nil))
                case "channels": AppActions.perform(.featureShowPremiumLimit, context, (.channels, nil))
                case "inactiveChannels": AppActions.perform(.featureShowInactiveChannels, context, (.join, nil))
                default: break
                }
            case "open":
                guard case let .sharedLinks(filter, _) = content, filter.data != nil else { return }
                let link = self.link(args[1].text)
                guard args[1] == .null || link != nil else { return }
                LoomScreens.present("folder.sharelink", context: context, native: ["filter": filter, "link": link as Any, "updated": { [weak self] (old: ExportedChatFolderLink, new: ExportedChatFolderLink?) in
                    self?.change(old.slug, new)
                }])
            default: break
            }
        }
    }
}
