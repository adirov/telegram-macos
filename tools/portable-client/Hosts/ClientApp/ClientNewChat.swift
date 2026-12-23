import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientPages {
    func newChat() {
        let contacts = ClientContacts(account.engine, account: account.account.peerId, labels: labels, avatars: avatars)
        let list = make("contacts.list", ["visible": true]) { [weak self] libraries in
            contacts.install(libraries)
            libraries.implementAction("navigate.chat") { arguments, _ in self?.openChat(arguments.first) }
        }
        guard let list, let page = make("client.contacts", extend: { contacts.install($0) }) else { return }
        page.embedded = { $0 == "screen:contacts" ? list : nil }
        page.emitted = { [weak self] name, arguments in
            let value = arguments.first?.asString ?? ""
            switch (name, value) {
            case ("search", _): contacts.search(value)
            case ("chosen", "new-group"): self?.newGroup()
            case ("chosen", "new-channel"): self?.newChannel()
            case ("chosen", "new-contact"): self?.newContact()
            default: return false
            }
            return true
        }
        clear()
        push("client.contacts", page, focus: ["search"])
    }

    private func openChat(_ id: Value?) { if let id = id?.asString.flatMap({ Int64($0) }) { chat(PeerId(id)) } }

    private func newContact() {
        let made = make("contacts.add") { [weak self] libraries in
            libraries.implementAction("navigate.chat") { arguments, call in if self?.isShown(call.origin) == true { self?.openChat(arguments.first) } }
        }
        if let made { show(made, button: "Modal.Create", focus: ["firstName"]) }
    }

    private func pickPeople(_ title: String, button: String, excluding: Set<PeerId> = [], _ done: @escaping ([Value]) -> Void) {
        let _ = (account.engine.data.get(TelegramEngine.EngineData.Item.Configuration.Limits()) |> deliverOnMainQueue).start(next: { [weak self] limits in
            let limit = max(1, Int(limits.maxGroupMemberCount) - excluding.count)
            self?.pickMembers(title, button: button, limit: limit, excluding: excluding) { done($0.map { ClientCreating.key($0.id) }) }
        })
    }

    private func newGroup() {
        pickPeople(labels.text("Telegram.SelectPeersController"), button: "Compose.Next") { [weak self] in self?.nameGroup($0) }
    }

    private func nameGroup(_ people: [Value]) {
        let made = make("group.create", ["peerIds": .list(people), "initialPeers": .list(people), "reportErrors": true]) { [weak self] libraries in
            libraries.implementAction("ui.publish") { arguments, call in
                guard let self, self.isShown(call.origin) else { return }
                if arguments.first == "pickPhoto" { return self.unavailable() }
                if let id = arguments.first?.asList?.first?.asString.flatMap({ Int64($0) }) { self.openGroup(PeerId(id)) }
            }
            libraries.implementAction("ui.pickPeers") { arguments, call in
                let options = arguments.count > 1 ? arguments[1].fields : nil, event = arguments.first?.asString ?? ""
                self?.pickPeople(options?["title"]?.asString ?? "", button: "Modal.OK", excluding: Set(ClientCreating.peers(options?["exclude"]?.asList ?? []))) { call.send(event, [.list($0)]) }
            }
        }
        if let made { push("group.create", made, button: "Compose.Create", focus: ["name"]) }
    }

    private func openGroup(_ id: PeerId) {
        let refused = account.creating.takeRefused(id)
        chat(id)
        if !refused.isEmpty { ask(ClientDialog(title: labels.text("InviteFailed.Title"), text: labels.refused(refused.map { labels.person($0) }), single: true)) }
    }

    private func newChannel() {
        let made = make("channel.create") { [weak self] libraries in
            libraries.implementAction("ui.publish") { arguments, call in
                guard let self, self.isShown(call.origin) else { return }
                if arguments.first == "pickPhoto" { self.unavailable() }
                if arguments.first == "inactiveChannels" { self.ask(ClientDialog(text: self.labels.text("Create.ChannelsTooMuch"), single: true)) }
            }
            libraries.implementAction("ui.done") { arguments, call in
                guard let self, self.isShown(call.origin), let id = arguments.first else { return }
                self.back()
                self.chooseAccess(id)
            }
        }
        if let made { push("channel.create", made, button: "Navigation.Next", focus: ["name"]) }
    }

    private func chooseAccess(_ id: Value) {
        let made = make("channel.visibility", ["peerId": id, "isChannel": true, "isNew": true]) { [weak self] libraries in
            for name in ["ui.open", "ui.push", "ui.share"] { libraries.implementAction(name) { _, _ in self?.unavailable() } }
            libraries.implementAsync("ui.request") { arguments, call in
                call.reply()
                if arguments.first?.asList?.first == "saved", self?.isShown(call.origin) == true { self?.openChat(id) }
            }
        }
        if let made { push("channel.visibility", made) }
    }
}
