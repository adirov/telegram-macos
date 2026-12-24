import Foundation
import LoomCore
import Postbox
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

struct GroupAccess {
    var highlightAdmins = false
    var canEditGroupInfo = false
    var canEditMembers = false
    var canAddMembers = false
    var isPublic = false
    var isCreator = false
    var canCreateInviteLink = false
    var canReport = true
    var canMakeVoiceChat = false
    var canManageGifts = false
    var canPostMessages = false
    var canManageDirect = false
    var canManageStories = false
}

fileprivate extension Peer {
    var groupAccess: GroupAccess {
        var access = GroupAccess()
        if let group = self as? TelegramGroup {
            access.highlightAdmins = true
            if case .creator = group.role {
                access.isCreator = true
                access.canCreateInviteLink = true
            }
            switch group.role {
            case .admin, .creator:
                access.canEditGroupInfo = true
                access.canEditMembers = true
                access.canAddMembers = true
                access.canReport = false
                access.canMakeVoiceChat = true
                access.canPostMessages = true
            case .member:
                break
            }
            if !group.hasBannedPermission(.banChangeInfo) {
                access.canEditGroupInfo = true
            }
            if !group.hasBannedPermission(.banAddMembers) {
                access.canAddMembers = true
            }
        } else if let channel = self as? TelegramChannel {
            let creator = channel.flags.contains(.isCreator)
            let rights = channel.adminRights?.rights
            access.highlightAdmins = true
            access.isPublic = channel.username != nil
            access.isCreator = creator
            access.canReport = !creator && rights == nil
            access.canEditGroupInfo = channel.hasPermission(.changeInfo)
            access.canEditMembers = channel.hasPermission(.banMembers)
            access.canAddMembers = channel.hasPermission(.inviteMembers) || creator || rights?.contains(.canInviteUsers) == true
            access.canManageGifts = creator || rights?.contains(.canPostMessages) == true
            access.canCreateInviteLink = rights?.contains(.canInviteUsers) == true
            access.canMakeVoiceChat = channel.hasPermission(.manageCalls)
            access.canManageStories = channel.hasPermission(.editStories) || creator
            access.canPostMessages = rights?.contains(.canPostMessages) ?? creator
            access.canManageDirect = rights?.contains(.canManageDirect) ?? creator
        }
        return access
    }

    var canInviteUsers: Bool {
        switch self {
        case let channel as TelegramChannel: return channel.hasPermission(.inviteMembers)
        case let group as TelegramGroup: return !group.hasBannedRights(.banAddMembers)
        default: return false
        }
    }
    var isUser: Bool { self is TelegramUser }
    var isGroup: Bool { self is TelegramGroup }
    var botInfo: BotUserInfo? { (self as? TelegramUser)?.botInfo }
    var username: String? { addressName }
    var isSupergroup: Bool {
        guard let channel = self as? TelegramChannel, case .group = channel.info else { return false }
        return true
    }

    var isBot: Bool {
        return botInfo != nil
    }

    var isChannel: Bool {
        guard let channel = self as? TelegramChannel, case .broadcast = channel.info else { return false }
        return true
    }

    var isAdmin: Bool {
        guard let channel = self as? TelegramChannel else { return false }
        return channel.adminRights != nil || channel.flags.contains(.isCreator)
    }

    var isGigagroup: Bool {
        return (self as? TelegramChannel)?.flags.contains(.isGigagroup) ?? false
    }
    var namePeerColor: PeerNameColor? {
        guard case let .preset(color)? = nameColor else { return nil }
        return color
    }

    func hasBannedRights(_ flags: TelegramChatBannedRightsFlags) -> Bool {
        switch self {
        case let channel as TelegramChannel: return channel.hasBannedPermission(flags) != nil
        case let group as TelegramGroup: return group.hasBannedPermission(flags)
        default: return false
        }
    }
}

struct OldSettings: OptionSet {
    var rawValue: UInt32
    init(rawValue: UInt32) { self.rawValue = rawValue }
    static let remote = OldSettings(rawValue: 1 << 1)
    static let contacts = OldSettings(rawValue: 1 << 2)
    static let groups = OldSettings(rawValue: 1 << 3)
    static let excludeBots = OldSettings(rawValue: 1 << 4)
    static let channels = OldSettings(rawValue: 1 << 5)
    static let bots = OldSettings(rawValue: 1 << 6)
    static let checkInvite = OldSettings(rawValue: 1 << 7)
    static let botAdminChannels = OldSettings(rawValue: 1 << 8)

    enum ChatSource: Equatable {
        case recent(count: Int)
        case localChannels(count: Int)
        case search(String)
    }

    func chatSource(for query: String) -> ChatSource {
        if !query.isEmpty { return .search(query.lowercased()) }
        return contains(.botAdminChannels) ? .localChannels(count: .max) : .recent(count: 100)
    }

    func allows(_ peer: Peer, exclude: Set<PeerId>) -> Bool {
        if exclude.contains(peer.id) { return false }
        if contains(.botAdminChannels), let channel = peer as? TelegramChannel {
            return channel.isChannel && channel.participationStatus == .member && channel.hasPermission(.addAdmins)
        }
        if peer.isGroup || peer.isSupergroup || peer.isGigagroup, contains(.groups) { return !contains(.checkInvite) || peer.canInviteUsers }
        if peer.isUser, !peer.isBot, contains(.contacts) { return true }
        if peer.isChannel, contains(.channels) { return !contains(.checkInvite) || peer.canInviteUsers }
        if peer.isBot, contains(.bots) { return true }
        return false
    }
}


private enum PickerItem {
    case separator(String)
    case peer(peer: Peer, presence: PeerPresence?, enabled: Bool, ignoreStatus: Bool, isLookSaved: Bool, savedStatus: String?)
}
private func translate(key: String, _ a: [Int]) -> String { key }
private func peerDisplayLetters(_ p: Peer) -> [String] { p.displayLetters }
private struct Views { let presences: [PeerId: PeerPresence] }
private struct Acc { let peerId: PeerId }
private enum Recent { case peers([Peer]), disabled }

private struct OldAvatars {
    static let prefix = "peer:"
    let roundsForumAvatars: Bool, peers: [PeerId: Peer]
    func avatarEquivalent(_ lhs: Peer, _ rhs: Peer) -> Bool {
        if lhs === rhs { return true }
        let lu = lhs as? TelegramUser, ru = rhs as? TelegramUser
        let ld = lu.map { $0.firstName == nil && $0.lastName == nil } ?? false
        let rd = ru.map { $0.firstName == nil && $0.lastName == nil } ?? false
        if ld || rd { return ld && rd }
        if lu == nil || ru == nil {
            if false { return lhs.isEqual(rhs) }
            guard lhs.isMonoForum == rhs.isMonoForum, (lhs is TelegramCommunity) == (rhs is TelegramCommunity) else { return false }
            let linked = (lhs as? TelegramChannel)?.linkedMonoforumId
            if linked != (rhs as? TelegramChannel)?.linkedMonoforumId { return false }
            if let linked, !roundsForumAvatars, lhs.isMonoForum, linked != lhs.id, peers[linked] != nil { return true }
        }
        if !roundsForumAvatars && lhs.isForumOrMonoForum != rhs.isForumOrMonoForum { return false }
        if let photo = lhs.smallProfileImage { return photo == rhs.smallProfileImage }
        guard rhs.smallProfileImage == nil, lhs.namePeerColor == rhs.namePeerColor else { return false }
        if let lu, let ru, lu.firstName == ru.firstName, lu.lastName == ru.lastName { return true }
        if let lc = lhs as? TelegramChannel, let rc = rhs as? TelegramChannel, lc.title == rc.title { return true }
        if let lg = lhs as? TelegramGroup, let rg = rhs as? TelegramGroup, lg.title == rg.title { return true }
        return peerDisplayLetters(lhs) == peerDisplayLetters(rhs)
    }

    static func parseAvatar(_ name: String) -> (peerId: PeerId, letters: CGFloat?, forceForum: Bool)? {
        guard name.hasPrefix(prefix) else { return nil }
        let forceForum = name.hasSuffix(":forum")
        let parts = name.dropFirst(prefix.count).dropLast(forceForum ? 6 : 0).split(separator: ":", omittingEmptySubsequences: false)
        guard let value = Int64(parts[0]) else { return nil }
        guard parts.count > 1 else { return (PeerId(value), nil, forceForum) }
        guard parts.count == 3, parts[1] == "letters", let pts = Double(parts[2]), pts >= 1, pts <= 200 else { return nil }
        return (PeerId(value), CGFloat(pts), forceForum)
    }

}
private enum Old {
    static func isPeerLess(_ lhs: Peer, _ rhs: Peer) -> Bool {
        let cmp: ComparisonResult
        switch (lhs.indexName, rhs.indexName) {
        case let (.title(a, _), .title(b, _)): cmp = a.compare(b)
        case let (.title(a, _), .personName(_, b, _, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedAscending : r
        case let (.personName(a, _, _, _), .title(b, _)): let r = a.compare(b); cmp = r == .orderedSame ? .orderedDescending : r
        case let (.personName(af, al, _, _), .personName(bf, bl, _, _)):
            let r = al.compare(bl)
            if r != .orderedSame { cmp = r }
            else if let c = af.first, let s = String(c).unicodeScalars.first, !CharacterSet.letters.contains(s) { cmp = .orderedDescending }
            else { cmp = af.compare(bf) }
        }
        return cmp == .orderedAscending
    }

    static func isGroupCompatible(_ peer: Peer) -> Bool {
        if let user = peer as? TelegramUser, let botInfo = user.botInfo { return botInfo.flags.contains(.worksWithGroups) }
        return true
    }

    static func matchesBotRequest(_ peer: Peer, _ peerType: ReplyMarkupButtonRequestPeerType) -> Bool {
        func matchUser(_ expected: Bool?) -> Bool {
            guard let expected else { return true }
            return (peer.usernames.first(where: \.isActive)?.username ?? peer.username != nil) == expected
        }
        func matchRights(_ required: TelegramChatAdminRights?, legacy: Bool) -> Bool {
            guard let required else { return true }
            if let ch = peer as? TelegramChannel { return required.rights.intersection(ch.adminRights?.rights ?? []) == required.rights }
            return legacy && peer.isAdmin
        }
        switch peerType {
        case .createBot: return false
        case let .user(u):
            guard (peer.isUser || peer.isBot), !peer.isDeleted, peer.isBot == (u.isBot ?? false) else { return false }
            return u.isPremium.map { peer.isPremium == $0 } ?? true
        case let .group(g):
            guard peer.isGroup || peer.isSupergroup || peer.isGigagroup, !g.isCreator || peer.groupAccess.isCreator, matchUser(g.hasUsername), g.isForum.map({ peer.isForum == $0 }) ?? true, !g.botParticipant || peer.groupAccess.canAddMembers else { return false }
            return matchRights(g.userAdminRights, legacy: true)
        case let .channel(c):
            guard peer.isChannel, !c.isCreator || peer.groupAccess.isCreator, matchUser(c.hasUsername) else { return false }
            return matchRights(c.userAdminRights, legacy: false)
        }
    }

    static func botRequirements(_ peerType: ReplyMarkupButtonRequestPeerType) -> (Value, Bool) {
        let base: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
        let groupFlags: [TelegramChatAdminRightsFlags] = [.canChangeInfo, .canPostMessages, .canManageDirect, .canEditMessages, .canDeleteMessages, .canPostStories, .canEditStories, .canDeleteStories, .canBanUsers, .canInviteUsers, .canPinMessages, .canAddAdmins, .canBeAnonymous, .canManageCalls, .canManageTopics]
        func rights(_ r: TelegramChatAdminRights?, stories: Bool) -> [Value] {
            guard let r else { return [] }
            return (stories ? groupFlags : base).compactMap { r.rights.contains($0) ? .string("\($0.rawValue)") : nil }
        }
        switch peerType {
        case .createBot: return (.record(["kind": .string("createBot"), "adminRights": .list([])]), false)
        case let .user(u): return (.record(["kind": .string("user"), "isPremium": u.isPremium.map(Value.bool) ?? .null, "adminRights": .list([])]), u.isPremium != nil)
        case let .group(g):
            let h = g.userAdminRights != nil || g.isForum != nil || g.isCreator || g.hasUsername != nil
            return (.record(["kind": .string("group"), "hasUsername": g.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(g.isCreator), "isForum": g.isForum.map(Value.bool) ?? .null, "adminRights": .list(h ? rights(g.userAdminRights, stories: true) : [])]), h)
        case let .channel(c):
            let h = c.userAdminRights != nil || c.isCreator || c.hasUsername != nil
            return (.record(["kind": .string("channel"), "hasUsername": c.hasUsername.map(Value.bool) ?? .null, "isCreator": .bool(c.isCreator), "adminRights": .list(h ? rights(c.botAdminRights, stories: false) : [])]), h)
        }
    }


    static func contacts(_ contacts: [Peer], accPeer: Peer, recent: Recent, blocks: [PeerPickerBlock], defaultSelected: [PeerId], exclude: Set<PeerId>, excludeBots: Bool, vis: PeerPickerVisibility, view: Views) -> [PickerItem] {
        var items: [PickerItem] = []; let isLookSaved = true, savedStatus: String? = nil
                                let ok: (Peer) -> Bool = { !$0.isDeleted && (!excludeBots || !$0.isBot) }
                                var peers = contacts.filter { ok($0) && vis.allowsActivity($0.id) }.sorted(by: Self.isPeerLess)
                                let all = peers + [accPeer]
                                var seen: Set<PeerId> = []
                                func add(_ p: Peer) {
                                    seen.insert(p.id)
                                    items.append(.peer(peer: p, presence: view.presences[p.id], enabled: !exclude.contains(p.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus))
                                }
                                for b in blocks {
                                    let ids = Set(b.peerIds)
                                    let found = all.filter { ids.contains($0.id) }
                                    guard !found.isEmpty else { continue }
                                    items.append(.separator(b.separator))
                                    for p in found where !seen.contains(p.id) { add(p) }
                                }
                                if !defaultSelected.isEmpty {
                                    let ds = Set(defaultSelected)
                                    for p in peers where ds.contains(p.id) && !seen.contains(p.id) { add(p) }
                                }
                                if case let .peers(rawRecent) = recent {
                                    let list = rawRecent.filter { !seen.contains($0.id) && (!excludeBots || ok($0)) && vis.allowsActivity($0.id) }
                                    if !list.isEmpty {
                                        items.append(.separator(translate(key: "SelectPeers.Frequent", [])))
                                        for p in list where !p.isEqual(accPeer) { add(p) }
                                        peers = peers.filter { !seen.contains($0.id) }
                                        if !peers.isEmpty { items.append(.separator(translate(key: "SelectPeers.Contacts", []))) }
                                    }
                                }
                                for p in peers where !p.isEqual(accPeer) && !seen.contains(p.id) {
                                    seen.insert(p.id)
                                    if Self.isGroupCompatible(p) { add(p) }
                                }

        return items
    }
    static func search(_ localPeers: [Peer], _ remotePair: ([Peer], Bool), q: String, settings: OldSettings, exclude: Set<PeerId>, vis: PeerPickerVisibility, account: Acc, presences: [PeerId: PeerPresence]) -> [PickerItem] {
        let excludeBots = settings.contains(.excludeBots), isLookSaved = true, savedStatus: String? = nil
                    let ok: (Peer) -> Bool = { p in !p.isDeleted && (!excludeBots || !p.isBot) && (!p.isChannel || settings.contains(.channels)) && (settings.contains(.groups) || (!p.isSupergroup && !p.isGroup)) }
                    
                    let loc = localPeers.filter { ok($0) && vis.allowsActivity($0.id) && $0.id != account.peerId && Self.isGroupCompatible($0) }
                    let locIds = Set(loc.map(\.id))
                    let glob = remotePair.0.filter { ok($0) && vis.allows($0, query: q) && $0.id != account.peerId && !locIds.contains($0.id) && Self.isGroupCompatible($0) }
                        var items: [PickerItem] = loc.map { .peer(peer: $0, presence: presences[$0.id], enabled: !exclude.contains($0.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus) }
                        if !glob.isEmpty {
                            items.append(.separator(translate(key: "Search.Separator.GlobalPeers", [])))
                            items += glob.map { .peer(peer: $0, presence: nil, enabled: !exclude.contains($0.id), ignoreStatus: false, isLookSaved: isLookSaved, savedStatus: savedStatus) }
                        }

        return items
    }
    static func members(_ list: [RenderedChannelParticipant], allLocal: [Peer], rem: ([Peer], [Peer]), q: String, settings: OldSettings, vis: PeerPickerVisibility, view: Views, account: Acc) -> [PickerItem] {
                                let ok: (Peer) -> Bool = { $0.isUser || ($0.isBot && !settings.contains(.excludeBots)) }
                                let c = allLocal.filter { ok($0) && vis.allowsActivity($0.id) }.map { ($0, view.presences[$0.id]) }
                                let g = (allLocal.filter { vis.showsAsStranger($0, q) } + rem.1).filter(ok).map { ($0, vis.allowsActivity($0.id) ? view.presences[$0.id] : nil) }

        let extra = (c, g); var items: [PickerItem] = [], seen: Set<PeerId> = [account.peerId]
                    for p in list where seen.insert(p.peer.id).inserted {
                        items.append(.peer(peer: p.peer._asPeer(), presence: p.presences[p.peer.id], enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil))
                    }
                    let users = extra.0.filter { seen.insert($0.0.id).inserted }
                    if !users.isEmpty {
                        items.append(.separator(translate(key: "Channel.SelectPeers.Contacts", [])))
                        items += users.map { .peer(peer: $0.0, presence: $0.1, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }
                    let glob = extra.1.filter { seen.insert($0.0.id).inserted }
                    if !glob.isEmpty {
                        items.append(.separator(translate(key: "Channel.SelectPeers.Global", [])))
                        items += glob.map { .peer(peer: $0.0, presence: $0.1, enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }

        return items
    }
    static func owners(_ admins: [RenderedChannelParticipant], _ members: [RenderedChannelParticipant], account: Acc) -> [PickerItem] {
        var items: [PickerItem] = [], seen: Set<PeerId> = [account.peerId]
                    func addGroup(_ list: [RenderedChannelParticipant], title: String?) {
                        let filtered = list.filter { !$0.peer._asPeer().isBot && seen.insert($0.peer.id).inserted }
                        guard !filtered.isEmpty else { return }
                        if let title { items.append(.separator(title)) }
                        items += filtered.map { .peer(peer: $0.peer._asPeer(), presence: $0.presences[$0.peer.id], enabled: true, ignoreStatus: false, isLookSaved: true, savedStatus: nil) }
                    }
                    addGroup(admins, title: translate(key: "Admins.GroupAdmins", []))
                    addGroup(members, title: translate(key: "Stats.GroupMembersTitle", []))

        return items
    }
    struct PV { let peers: [PeerId: Peer] }
    struct PL { let participants: [GroupParticipant] }
    static func group(_ list: PL, pv: PV, q: String, account: Acc) -> [RenderedChannelParticipant]? {
        let lower = q.lowercased()
        guard let creator = list.participants.first(where: { if case .creator = $0 { return true }; return false }).flatMap({ pv.peers[$0.peerId] }) else { return nil }
                    let rendered: [RenderedChannelParticipant] = list.participants.compactMap { part in
                        guard let peer = pv.peers[part.peerId] else { return nil }
                        let item: RenderedChannelParticipant
                        switch part {
                        case .creator: item = RenderedChannelParticipant(participant: .creator(id: peer.id, adminInfo: nil, rank: nil), peer: .init(peer))
                        case .admin:
                            let info = ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: .internal_groupSpecific), promotedBy: creator.id, canBeEditedByAccountPeer: creator.id == account.peerId)
                            item = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: info, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
                        case .member:
                            item = RenderedChannelParticipant(participant: .member(id: peer.id, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(peer), peers: [creator.id: .init(creator), peer.id: .init(peer)])
                        }
                        if lower.isEmpty { return item }
                        return peer.displayTitle.lowercased().components(separatedBy: " ").contains { $0.hasPrefix(lower) } ? item : nil
                    }

        return rendered
    }
}

final class OldRulesComparisonTests: XCTestCase {
    private var g = SystemRandomNumberGenerator()
    private func flip(_ n: Int = 2) -> Bool { Int.random(in: 0..<n, using: &g) == 0 }
    private func pick<T>(_ a: [T]) -> T { a.randomElement(using: &g)! }
    private func maybe<T>(_ v: @autoclosure () -> T) -> T? { flip() ? v() : nil }
    private let names = ["Anna", "anna b", "Boris", "1st", "", "Z", "Bell Anna", "\u{1F600}x"]
    private func adminRights() -> TelegramChatAdminRightsFlags { pick([[], [.canInviteUsers], [.canAddAdmins], [.canPostMessages, .canPinMessages], [.canPostMessages, .canInviteUsers, .canPostStories], TelegramChatAdminRightsFlags(rawValue: Int32.random(in: 0..<(1 << 18), using: &g))]) }
    private func banned() -> TelegramChatBannedRightsFlags { pick([[], [.banAddMembers], [.banPinMessages], [.banAddMembers, .banChangeInfo]]) }
    private func handles() -> [TelegramPeerUsername] { pick([[], [.init(flags: [], username: "off")], [.init(flags: [.isActive], username: "on")]]) }
    private let photos: [TelegramMediaImageRepresentation] = (1...2).map { TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: LocalFileMediaResource(fileId: $0), progressiveSizes: [], immediateThumbnailData: nil) }
    private func peer() -> Peer {
        let v = Int64.random(in: 1...9, using: &g), color = pick([PeerNameColor?.none, .red, .blue]), photo = flip(3) ? [pick(photos)] : []
        switch Int.random(in: 0..<8, using: &g) {
        case 0...3: return PickerPeers.user(v, flip(5) ? nil : pick(names), last: maybe(pick(names)), bot: flip(3) ? pick([[], [.worksWithGroups]]) : nil, flags: flip() ? [.isPremium] : [], username: maybe("u"), usernames: handles(), color: color.map { .preset($0) }, photo: photo)
        case 4: return PickerPeers.group(v, pick(names), role: pick([.member, .creator(rank: nil), .admin(TelegramChatAdminRights(rights: adminRights()), rank: nil)]), banned: banned())
        case 5: return TelegramCommunity(id: PickerPeers.id(v, Namespaces.Peer.CloudChannel), accessHash: nil, title: pick(names), photo: photo, creationDate: 0, participationStatus: .member, flags: flip() ? [.isCreator] : [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        default:
            var flags: TelegramChannelFlags = []
            for f in [TelegramChannelFlags.isCreator, .isForum, .isGigagroup, .isMonoforum] where flip(3) { flags.insert(f) }
            return PickerPeers.channel(v, pick(names), group: flip(), flags: flags, rights: maybe(adminRights()), banned: maybe(banned()), membership: pick([.member, .left, .kicked]), username: maybe("c"), usernames: handles(), color: color, photo: photo, linked: maybe(PickerPeers.id(Int64.random(in: 1...3, using: &g), Namespaces.Peer.CloudChannel)))
        }
    }
    private func many(_ n: Int = 10) -> [Peer] { (0..<Int.random(in: 0...n, using: &g)).map { _ in peer() } }
    private func ids(_ from: [Peer]) -> [PeerId] { from.map(\.id).filter { _ in flip(3) } }
    private func vis(_ from: [Peer]) -> PeerPickerVisibility {
        let hidden = Set(ids(from)), strangers = Set(ids(from))
        return .init(isPrivate: flip(), hiddenPeerIds: flip() ? hidden : [], allowsActivity: { !hidden.contains($0) }, showsAsStranger: { p, q in strangers.contains(p.id) && q.count % 2 == 1 })
    }
    private func presences(_ from: [Peer]) -> [PeerId: PeerPresence] { from.reduce(into: [:]) { if flip() { $0[$1.id] = TelegramUserPresence(status: .lastWeek(isHidden: false), lastActivity: Int32.random(in: 0...99, using: &g)) } } }
    private func text(_ peer: Peer, _ presence: PeerPresence?, _ enabled: Bool) -> String { "\(ObjectIdentifier(peer)) \((presence as? TelegramUserPresence)?.lastActivity ?? -1) \(enabled)" }
    private func text(_ items: [PickerItem]) -> [String] { items.map { switch $0 { case let .separator(t): return t; case let .peer(p, pr, e, i, l, s): XCTAssertTrue(!i && l && s == nil); return text(p, pr, e) } } }
    private func text(_ rows: [PeerPickerRow]) -> [String] {
        rows.map { switch $0 {
        case let .peer(p, pr, e): return text(p, pr, e)
        case let .section(s): switch s {
            case let .block(t): return t
            case .frequent: return "SelectPeers.Frequent"
            case .contacts: return "SelectPeers.Contacts"
            case .globalPeers: return "Search.Separator.GlobalPeers"
            case .memberContacts: return "Channel.SelectPeers.Contacts"
            case .memberGlobal: return "Channel.SelectPeers.Global"
            case .groupAdmins: return "Admins.GroupAdmins"
            case .groupMembers: return "Stats.GroupMembersTitle"
            }
        } }
    }
    private func rendered(_ peers: [Peer]) -> [RenderedChannelParticipant] { let p = presences(peers); return peers.map { .init(participant: .creator(id: $0.id, adminInfo: nil, rank: nil), peer: .init($0), presences: p) } }

    func testSameAsBefore() {
        let me = PickerPeers.user(1, "Me"), acc = Acc(peerId: me.id)
        var nonEmpty = 0, matched = 0, equal = 0
        for _ in 0..<40_000 {
            let a = (many() + (flip() ? [me] : [])).shuffled(using: &g), b = many(), c = many(), all = a + b + c, v = vis(all), pr = presences(all), ex = Set(ids(all)), raw = UInt32.random(in: 0..<512, using: &g), q = pick(["", "a", "An", "bell", "x"])
            let new = PeerPickerSettings(rawValue: raw), old = OldSettings(rawValue: raw)
            let blocks = (0..<Int.random(in: 0...2, using: &g)).map { PeerPickerBlock(separator: "b\($0)", peerIds: ids(all + [me])) }, sel = ids(all), bots = flip(), rec = maybe(b)
            let r1 = text(Old.contacts(a, accPeer: me, recent: rec.map { .peers($0) } ?? .disabled, blocks: blocks, defaultSelected: sel, exclude: ex, excludeBots: bots, vis: v, view: Views(presences: pr)))
            XCTAssertEqual(r1, text(PeerPickerRules.contactRows(contacts: a, account: me, recent: rec, blocks: blocks, defaultSelected: sel, excluded: ex, excludeBots: bots, visibility: v, presence: { pr[$0] })))
            nonEmpty += r1.isEmpty ? 0 : 1
            let m = PeerPickerRules.contactMatches(local: a, remote: b, query: q, settings: new, visibility: v, accountPeerId: me.id)
            XCTAssertEqual(text(Old.search(a, (b, false), q: q, settings: old, exclude: ex, vis: v, account: acc, presences: pr)), text(PeerPickerRules.contactMatchRows(m, excluded: ex, presences: pr)))
            let list = rendered(c), found = PeerPickerRules.memberMatches(local: a, remote: b, query: q, visibility: v, presences: pr)
            XCTAssertEqual(text(Old.members(list, allLocal: a, rem: ([], b), q: q, settings: old, vis: v, view: Views(presences: pr), account: acc)), text(PeerPickerRules.memberRows(list, contacts: found.contacts, global: found.global, accountPeerId: me.id)))
            let admins = rendered(a)
            XCTAssertEqual(text(Old.owners(admins, list, account: acc)), text(PeerPickerRules.ownerRows(admins: admins, members: list, accountPeerId: me.id)))
            let known = all.filter { _ in !flip(5) }.reduce(into: [PeerId: Peer]()) { $0[$1.id] = $1 }
            var listed = Set<PeerId>()
            let parts: [GroupParticipant] = all.filter { listed.insert($0.id).inserted }.map { flip(4) ? .creator(id: $0.id, rank: nil) : flip() ? .admin(id: $0.id, invitedBy: me.id, invitedAt: 0, rank: nil) : .member(id: $0.id, invitedBy: me.id, invitedAt: 0, rank: nil) }
            let o = Old.group(.init(participants: parts), pv: .init(peers: known), q: q, account: acc), n = PeerPickerRules.groupMembers(parts, peers: known, query: q, accountPeerId: me.id, title: { $0.displayTitle })
            XCTAssertEqual(o, n); XCTAssertEqual(o?.map(\.peers), n?.map(\.peers))
            let peers = all + [peer()]
            let request: ReplyMarkupButtonRequestPeerType = pick([.user(.init(isBot: maybe(flip()), isPremium: maybe(flip()))),
                .group(.init(isCreator: flip(), hasUsername: maybe(flip()), isForum: maybe(flip()), botParticipant: flip(), userAdminRights: maybe(TelegramChatAdminRights(rights: adminRights())), botAdminRights: nil)),
                .channel(.init(isCreator: flip(), hasUsername: maybe(flip()), userAdminRights: maybe(TelegramChatAdminRights(rights: adminRights())), botAdminRights: maybe(TelegramChatAdminRights(rights: adminRights()))))])
            let need = Old.botRequirements(request), needs = PeerPickerRules.botRequirements(request) { "\($0.rawValue)" }
            XCTAssertEqual(need.0, needs.record); XCTAssertEqual(need.1, needs.hasHeader)
            for p in peers {
                let hit = Old.matchesBotRequest(p, request); matched += hit ? 1 : 0
                XCTAssertEqual(hit, PeerPickerRules.matchesBotRequest(p, request))
                XCTAssertEqual(old.allows(p, exclude: ex), new.allows(p, exclude: ex))
                let other = peer(), rounds = flip()
                let was = OldAvatars(roundsForumAvatars: rounds, peers: known).avatarEquivalent(p, other); equal += was ? 1 : 0
                XCTAssertEqual(was, PeerAvatarRules(roundsForumAvatars: rounds, isSynthetic: { _ in false }, letters: { $0.displayLetters }).looksSame(p, other) { known[$0] != nil })
            }
            let name = (0..<Int.random(in: 0...5, using: &g)).reduce(pick(["peer:", "peerLook:", ""])) { s, _ in s + pick(["12", ":", ":letters:", "letters", "14.5", ":forum", "-3", "0", "201", "x"]) }
            guard !name.hasPrefix("peer:-") else { continue }
            let x = OldAvatars.parseAvatar(name), y = PeerAvatarName(name)
            XCTAssertEqual(x?.peerId, y?.peerId); XCTAssertEqual(x?.letters, y?.letters); XCTAssertEqual(x?.forceForum, y?.forceForum)
        }
        print("COMPARED nonEmpty \(nonEmpty) matched \(matched) equal \(equal)")
        XCTAssertTrue(nonEmpty > 1000 && matched > 1000 && equal > 1000)
    }
}
