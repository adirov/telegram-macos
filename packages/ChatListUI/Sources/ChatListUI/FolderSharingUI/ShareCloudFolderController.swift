import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public final class FolderLinkBinding: LoomBoundLibrary, LoomPageBackend {
    private typealias Item = TelegramEngine.EngineData.Item
    let id: Int32
    private let link: ExportedChatFolderLink?, included: [PeerId], exposed: [PeerId], context: any AccountContextProtocol
    private(set) var saved: ExportedChatFolderLink?, deleted = false

    private let filter: ChatListFilter, updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let filter: ChatListFilter = arguments.native("filter"),
              let updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = arguments.native("updated") else { return nil }
        (self.context, self.filter, self.updated, link) = (context, filter, updated, arguments.native("link"))
        let visibility = HiddenChatsContext.context(for: context.account).current
        id = filter.folderSharingId
        included = (filter.data?.includePeers.peers ?? []).filter { visibility.isVisible($0) }
        exposed = (link?.peerIds ?? []).filter { visibility.isVisible($0) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["folderName"] = filter.data == nil ? .null : .string(filter.title)
        screen.state["includedIds"] = .record(included.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) })
        screen.state["link"] = link.map { ["url": .string($0.link), "title": .string($0.title), "peers": exposed.loomValue] } ?? .null
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .linkPeers else { return nil }
        var seen = Set<PeerId>()
        let ids = (exposed + included).filter { seen.insert($0).inserted }
        let list = context.engine.data.subscribe(EngineDataList(ids.map(Item.Peer.Peer.init(id:))))
        return (combineLatest(list, HiddenChatsContext.context(for: context.account).visibility) |> deliverOnMainQueue).start(next: { items, visibility in
            let peers = items.compactMap { $0?._asPeer() }.filter { visibility.isVisible($0.id) && ($0 as? TelegramGroup)?.migrationReference == nil }
            emit(LoomAppDataUpdate(["ready": true, "peers": .list(peers.map { peer in
                let kind = switch peer {
                case let user as TelegramUser: user.botInfo == nil ? "user" : "bot"
                case let channel as TelegramChannel: channel.isChannel ? "channel" : "group"
                default: "group"
                }
                return ["id": .peerKey(peer.id), "title": .string(peer.displayTitle), "kind": .string(kind), "eligible": .bool(peerCanBeSharedInFolder(peer))]
            })], native: peers))
        }).dispose
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch write.fields {
        case let .editLink(title, peers): edit(title, peers, call)
        case .deleteLink:
            guard let link else { call.fail("failed"); break }
            let request = context.engine.peers.deleteChatFolderLink(filterId: id, link: link) |> map { (_: Never) -> Void in } |> then(.single(()))
            call.complete(request, value: { [self] in
                result(nil)
                return "deleted"
            })
        default: return false
        }
        return true
    }

    private func edit(_ title: String, _ peers: [Value], _ call: LoomCall) {
        guard let link else { return call.fail("failed") }
        let selected = Set(peers.compactMap(PeerId.init(loomArgument:))), original = Set(link.peerIds), additions = selected.subtracting(original)
        guard !selected.isEmpty, additions.isSubset(of: included), selected.intersection(original).isSubset(of: exposed) else { return call.fail("failed") }
        let chosen = selected.union(original.subtracting(exposed))
        let changed = chosen == original ? nil : link.peerIds.filter(chosen.contains) + additions.sorted()
        let resolved = context.engine.data.get(EngineDataMap((changed ?? []).map(Item.Peer.Peer.init(id:))))
        let request = combineLatest(resolved, HiddenChatsContext.context(for: context.account).visibility) |> take(1) |> castError(String.self)
        |> mapToSignal { [engine = context.engine, id] peers, visibility -> Signal<ExportedChatFolderLink, String> in
            for id in changed ?? [] {
                guard let peer = peers[id] ?? nil, PeerReference(peer._asPeer()) != nil else { return .fail("unresolved") }
                if additions.contains(id) && (!visibility.isVisible(id) || !peerCanBeSharedInFolder(peer._asPeer())) { return .fail("failed") }
            }
            return engine.peers.editChatFolderLink(filterId: id, link: link, title: title, peerIds: changed, revoke: false) |> mapError { _ in "failed" }
        }
        call.complete(request, value: { [self] saved in
            result(saved)
            return "saved"
        }, error: Value.string)
    }

    func result(_ saved: ExportedChatFolderLink?) { (self.saved, deleted) = (saved, saved == nil) }

    public func finish(_ result: Value) {
        guard let link else { return }
        if result == "saved", let saved { updated(link, saved) }
        if result == "deleted", deleted { updated(link, nil) }
    }
}
