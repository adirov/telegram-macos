import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientChatSearch {
    static let field = "chat-search"
    static let closed: [String: Value] = ["seek": .null, "seekText": ""]
    private static let policy = "chat.header.search-policy"
    private static let ahead = 5

    private let app: ClientApp
    private let menus: ClientMenus
    private let feed: ClientSearchFeed
    private let reveal: (MessageId) -> Void
    private var query = ClientSearchQuery()
    private var found: [MessageId] = []
    private var index = -1
    private var isAsked = false

    init(_ app: ClientApp, menus: ClientMenus, feed: ClientSearchFeed, place: PeerAndThreadId, reveal: @escaping (MessageId) -> Void) {
        (self.app, self.menus, self.feed, self.reveal) = (app, menus, feed, reveal)
        query.limit(to: place.peerId, thread: place.threadId)
        feed.changed = { [weak self] in self?.receive() }
        present()
    }

    deinit { feed.stop() }

    func handle(_ name: String, _ text: String) -> Bool {
        switch name {
        case "seek": find(text)
        case "seekOlder": step(older: true)
        case "seekNewer": step(older: false)
        default: return false
        }
        return true
    }

    private func find(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query.text else { return }
        query.text = text
        (index, isAsked) = (-1, true)
        if text.isEmpty {
            (found, isAsked) = ([], false)
            feed.stop()
        } else {
            feed.search(query, typed: true)
        }
        present()
    }

    private func receive() {
        let ids = feed.messages.map(\.id), previous = isAsked ? [] : found
        let page = menus.ask(Self.policy, "page", [.int(previous.count), .int(ids.count), .bool(ids.starts(with: previous)), .int(index)]).fields ?? [:]
        (found, isAsked) = (ids, false)
        index = page["index"]?.asInt ?? -1
        if page["jump"]?.isTruthy == true { jump() }
        present()
    }

    private func step(older: Bool) {
        guard !found.isEmpty, !isAsked, let next = menus.ask(Self.policy, "step", [.bool(older), .int(index), .int(found.count)]).asInt else { return }
        index = next
        jump()
        present()
    }

    private func jump() {
        guard found.indices.contains(index) else { return }
        reveal(found[index])
        if index >= found.count - Self.ahead { feed.more() }
    }

    private func present() {
        let facts: Value = ["group": false, "supergroup": false, "loaded": .int(found.count), "index": .int(index), "total": .int(feed.total)]
        let controls = menus.ask(Self.policy, "controls", [facts]).fields ?? [:]
        app.show(["seek": [
            "current": controls["current"] ?? 0, "total": .int(found.isEmpty ? 0 : controls["total"]?.asInt ?? 0), "loading": .bool(isAsked), "empty": .bool(found.isEmpty && !isAsked && !query.text.isEmpty),
            "older": .bool(!isAsked && controls["previous"]?.isTruthy == true), "newer": .bool(!isAsked && controls["next"]?.isTruthy == true),
        ]])
    }
}
