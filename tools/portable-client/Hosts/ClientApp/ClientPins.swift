import CLoomHost
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientPinView: Equatable {
    private(set) var newest: MessageId?
    private(set) var followed: MessageId?
    private var visible: [MessageId] = []
    private var isReached = false

    mutating func look(_ ids: [MessageId]) {
        visible = ids
        newest = ids.filter { $0.namespace == Namespaces.Message.Cloud }.max() ?? newest
        guard let followed else { return }
        if ids.contains(followed) { isReached = true } else if isReached { self.followed = nil }
    }

    mutating func follow(_ id: MessageId) { (followed, isReached) = (id, visible.contains(id)) }

    func facts(_ pins: [MessageId], hidden: Set<String>) -> Value {
        ["kind": "pinnedIndex", "thread": false, "pins": .list(pins.map { pin in
            ["inRange": .bool(newest.map { pin <= $0 } ?? true), "dismissed": .bool(hidden.contains(ClientHiddenPins.key(pin))), "atLimit": .bool(followed.map { pin >= $0 } ?? false)]
        })]
    }
}

struct ClientHiddenPins: Codable, Equatable {
    static let limit = 1000
    static let entry = applicationSpecificPreferencesKey(900)

    private(set) var keys: [String] = []

    static func key(_ id: MessageId) -> String { "\(id.peerId.toInt64()) \(id.namespace) \(id.id)" }

    mutating func add(_ ids: [MessageId]) {
        let added = ids.map(Self.key)
        keys = (keys.filter { !added.contains($0) } + added).suffix(Self.limit)
    }
}

final class ClientPins {
    private static let page = 100

    private let screen: Screen
    private let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let menus: ClientMenus
    private let media: ClientMedia
    private let place: PeerAndThreadId
    private let reveal: (MessageId) -> Void
    private let watching = MetaDisposable()
    private let acting = MetaDisposable()
    private var pins: [Message] = []
    private var hidden = Set<String>()
    private var isAllowed = false
    private var view = ClientPinView()
    private var shown: Value?
    private var item: ClientItem?

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, menus: ClientMenus, media: ClientMedia, place: PeerAndThreadId, reveal: @escaping (MessageId) -> Void) throws {
        (self.app, self.account, self.engine, self.labels, self.menus, self.media, self.place, self.reveal) = (app, account, engine, labels, menus, media, place, reveal)
        screen = try app.screen("client.pins", libraries: { _ in })
        screen.emitted = { [weak self] name, _ in self?.handle(name) ?? false }
        screen.draw { [weak self] in self?.draw($0, $1, $2) ?? false }
        app.show(["pins": false])
        app.place(screen, "pins")
        let pinned = account.viewTracker.aroundMessageHistoryViewForLocation(place.location, index: .upperBound, anchorIndex: .upperBound, count: Self.page, fixedCombinedReadStates: nil, tag: .tag(.pinned))
        watching.set((combineLatest(pinned, account.postbox.peerView(id: place.peerId), account.postbox.preferencesView(keys: [ClientHiddenPins.entry])) |> deliverOnMainQueue).start(next: { [weak self] history, peer, preferences in
            guard let self else { return }
            if !history.0.isLoading || !history.0.entries.isEmpty { self.pins = history.0.entries.map(\.message) }
            self.hidden = Set((preferences.values[ClientHiddenPins.entry]?.get(ClientHiddenPins.self) ?? ClientHiddenPins()).keys)
            self.isAllowed = Self.canPin(peerViewMainPeer(peer), inPrivate: peer.peerId == account.peerId || (peer.cachedData as? CachedUserData)?.canPinMessages == true)
            self.present()
        }))
    }

    deinit {
        watching.dispose()
        acting.dispose()
    }

    static func canPin(_ peer: Peer?, inPrivate: Bool) -> Bool {
        if let channel = peer as? TelegramChannel { return channel.hasPermission(.pinMessages) }
        guard let group = peer as? TelegramGroup else { return inPrivate }
        return group.role != .member || group.defaultBannedRights?.flags.contains(.banPinMessages) != true
    }

    static func excerpt(_ text: String, _ entities: [MessageTextEntity]) -> String {
        let covered = entities.filter { $0.type == .Spoiler }.map(\.range)
        var offset = 0
        return String(text.map { character -> Character in
            let start = offset
            offset += character.utf16.count
            if character.isNewline { return " " }
            return !character.isWhitespace && covered.contains { $0.contains(start) } ? "\u{283f}" : character
        })
    }

    private func preview(_ message: Message) -> String {
        guard !message.text.isEmpty, labels.service(message) == nil else { return labels.preview(message) }
        return [labels.media(message), Self.excerpt(message.text, message.textEntitiesAttribute?.entities ?? [])].compactMap { $0 }.joined(separator: ", ")
    }

    func look(_ ids: [MessageId]) {
        view.look(ids)
        present()
    }

    private var current: (index: Int, message: Message)? {
        guard !pins.isEmpty, let index = menus.ask("chat.screen.mode-policy", "format", [view.facts(pins.map(\.id), hidden: hidden)]).asInt, pins.indices.contains(index),
              !hidden.contains(ClientHiddenPins.key(pins[index].id)) else { return nil }
        return (index, pins[index])
    }

    private func present() {
        guard let (index, message) = current else {
            guard shown != nil else { return }
            (shown, item) = (nil, nil)
            return app.show(["pins": false])
        }
        item = media.item(message).flatMap { [.photo, .video, .animation, .round].contains($0.kind) ? $0 : nil }
        let facts: Value = [
            "id": .string(ClientHiddenPins.key(message.id)), "order": .int(index), "index": .int(pins.count - 1 - index), "total": .int(pins.count), "latest": .bool(index == pins.count - 1),
            "text": .string(preview(message)), "quiet": .bool(message.text.isEmpty), "thumb": item.map { .string(Self.thumbnail + $0.key) } ?? "", "round": .bool(item?.kind == .round),
        ]
        guard facts != shown else { return }
        if shown == nil { app.show(["pins": true]) }
        shown = facts
        screen.send("pinned", [facts])
        loom_host_redraw()
    }

    private static let thumbnail = "client-pin:"

    private func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard name.hasPrefix(Self.thumbnail) else { return false }
        guard let item, name.dropFirst(Self.thumbnail.count) == item.key else { return true }
        media.cover(item, canvas, rect)
        return true
    }

    private func handle(_ name: String) -> Bool {
        guard let message = current?.message else { return true }
        switch name {
        case "openPinned":
            reveal(message.id)
            view.follow(message.id)
            present()
        case "dismissPinned": pins.count > 1 ? choose(message.id) : remove(message.id)
        case "hidePinned": remove(message.id)
        default: return false
        }
        return true
    }

    private func choose(_ id: MessageId) {
        let ids = pins.map(\.id), all = app.strings.formatted("Chat.Pinned.UnpinAll", [.int(ids.count)]) ?? ""
        let items: [Value] = isAllowed
            ? [["title": .string(labels.text("Chat.Confirm.Unpin.Header")), "icon": "menu_unpin", "id": "one"], ["title": .string(all), "icon": "menu_delete", "id": "all", "destructive": true]]
            : [["title": .string(labels.text("Chat.Context.Pinned.Hide")), "icon": "menu_unpin", "id": "one"], ["title": .string(labels.text("Chat.Pinned.DontShow")), "icon": "menu_hide", "id": "all"]]
        app.choose(items) { [weak self] in $0.asString == "all" ? self?.removeAll(ids) : self?.remove(id) }
    }

    private func remove(_ id: MessageId) {
        guard isAllowed else { return hide([id]) }
        app.ask(ClientDialog(title: labels.text("Chat.Confirm.Unpin.Header"), text: labels.text("Chat.Confirm.Unpin"), ok: labels.text("Chat.Confirm.Unpin.OK"))) { [weak self] in
            guard let self, $0 == "ok" else { return }
            self.act(self.engine.messages.requestUpdatePinnedMessage(peerId: self.place.peerId, update: .clear(id: id)) |> ignoreValues, [id])
        }
    }

    private func removeAll(_ ids: [MessageId]) {
        guard isAllowed else { return hide(ids) }
        let text = app.strings.formatted("Chat.UnpinAllMessagesConfirmation", [.int(ids.count)]) ?? ""
        app.ask(ClientDialog(text: text, ok: labels.text("Chat.Confirm.Unpin.OK"), destructive: true)) { [weak self] in
            guard let self, $0 == "ok" else { return }
            self.act(self.engine.messages.requestUnpinAllMessages(peerId: self.place.peerId, threadId: self.place.threadId), ids)
        }
    }

    private func act(_ request: Signal<Never, UpdatePinnedMessageError>, _ ids: [MessageId]) {
        if app.sample { return acting.set(ClientSample.pin(ids, false, account.postbox).start()) }
        acting.set((request |> deliverOnMainQueue).start(error: { [app, labels] _ in app.ask(ClientDialog(text: labels.text("UnknownError"), single: true)) { _ in } }))
    }

    private func hide(_ ids: [MessageId]) {
        let _ = account.postbox.transaction { transaction in
            transaction.updatePreferencesEntry(key: ClientHiddenPins.entry) { entry in
                var hidden = entry?.get(ClientHiddenPins.self) ?? ClientHiddenPins()
                hidden.add(ids)
                return PreferencesEntry(hidden)
            }
        }.start()
    }
}
