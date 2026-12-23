import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientContacts {
    struct Person {
        let peer: Peer
        let presence: TelegramUserPresence?
    }

    private let engine: TelegramEngine
    private let account: PeerId
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let query = ValuePromise("", ignoreRepeated: true)

    init(_ engine: TelegramEngine, account: PeerId, labels: ClientLabels, avatars: ClientAvatars) { (self.engine, self.account, self.labels, self.avatars) = (engine, account, labels, avatars) }

    func search(_ text: String) { query.set(text) }

    private var people: Signal<[Person], NoError> {
        let account = account, labels = labels
        return combineLatest(queue: .mainQueue(), engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), query.get()) |> map { list, text in
            let people = list.peers.filter { $0.id != account }.map { Person(peer: $0._asPeer(), presence: list.presences[$0.id]?._asPresence()) }
            return Self.found(people, text, name: { labels.person($0) })
        }
    }

    static func found(_ people: [Person], _ text: String, name: (Peer) -> String) -> [Person] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return people }
        let username = text.hasPrefix("@") ? String(text.dropFirst()) : text, digits = text.filter(\.isNumber), isPhone = digits.count > 2 && text.allSatisfy { $0.isNumber || "+-() ".contains($0) }
        return people.filter { person in
            let name = name(person.peer).lowercased()
            return name.hasPrefix(text) || name.contains(" " + text) || !username.isEmpty && person.peer.addressName?.lowercased().hasPrefix(username) == true
                || isPhone && (person.peer as? TelegramUser)?.phone?.contains(digits) == true
        }
    }

    func install(_ libraries: LoomLibraries) {
        libraries.implementSource("contacts.directory") { [self] _, _, emit in
            let watching = (people |> deliverOnMainQueue).start(next: { [avatars, labels] people in
                emit(["items": .list(people.map { Self.record($0, title: labels.person($0.peer), avatar: avatars.name($0.peer)) }), "now": .int(Int(Date().timeIntervalSince1970)), "timeDifference": 0])
            })
            return { watching.dispose() }
        }
        libraries.implementAsync("contacts.firstVisible") { arguments, call in call.reply(arguments.first?.asList?.first ?? .null) }
    }

    static func record(_ person: Person, title: String, avatar: String) -> Value {
        let peer = person.peer
        return ["id": .string(String(peer.id.toInt64())), "title": .string(title), "avatar": .string(avatar), "isSelf": false, "deleted": .bool(peer.isDeleted), "presence": person.presence.map(presence) ?? .null, "scam": .bool(peer.isScam),
                "fake": .bool(peer.isFake), "verified": .bool(peer.isVerified), "premium": false, "hasEmojiStatus": false, "hasVerificationIcon": false]
    }

    private static func presence(_ presence: TelegramUserPresence) -> Value {
        switch presence.status {
        case let .present(until): return ["status": "online", "at": .int(Int(until))]
        case .recently: return ["status": "recently", "at": .int(Int(presence.lastActivity))]
        case .lastWeek: return ["status": "lastWeek"]
        case .lastMonth: return ["status": "lastMonth"]
        case .none: return ["status": "longAgo"]
        }
    }
}
