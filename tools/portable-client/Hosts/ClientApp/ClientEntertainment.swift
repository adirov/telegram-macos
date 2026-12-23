import Foundation
import LoomCore
import Postbox
import TelegramCore

extension ClientStickerSources.Ban {
    init?(_ peer: Peer?, _ right: TelegramChatBannedRightsFlags) {
        if let channel = peer as? TelegramChannel, let (until, isPersonal) = channel.hasBannedPermission(right) {
            self.init(until: until, isPersonal: isPersonal)
        } else if (peer as? TelegramGroup)?.hasBannedPermission(right) == true {
            self.init(until: Int32.max, isPersonal: false)
        } else {
            return nil
        }
    }
}

extension ClientLabels {
    func obstacle(_ pick: ClientStickerPanel.Pick, _ header: ClientChatHeader, isEditing: Bool, now: Int32) -> String? {
        switch pick {
        case .text, .emoji: return nil
        case .sticker, .gif: break
        }
        if isEditing { return text("Chat.Edit.Attach.Error") }
        let left = header.isSlow ? header.slowUntil - now : 0
        return left > 0 ? text("Channel.SlowMode.ToolTip", String(left / 60), (left % 60 < 10 ? "0" : "") + String(left % 60)) : nil
    }
}

extension ClientMain {
    var isOwnChat: Bool { place?.peerId == account.peerId }

    func openStickers() {
        do {
            if stickers == nil {
                let made = try ClientStickerPanel(app, account: account, engine: engine, media: media, labels: labels) { [weak self] in self?.pick($0) }
                stickers = made
                app.place(made.screen, "picker")
            }
            stickers?.restrict(header, isOwnChat: isOwnChat)
            stickers?.appear()
        } catch {
            Log.warn("\(error)")
            app.show(["picker": false])
        }
    }

    private func pick(_ pick: ClientStickerPanel.Pick) {
        guard let place else { return }
        let current = drafts[place] ?? Draft()
        if let obstacle = labels.obstacle(pick, header, isEditing: current.edit != nil, now: Int32(Date().timeIntervalSince1970)) {
            return app.ask(ClientDialog(text: obstacle, single: true)) { _ in }
        }
        switch pick {
        case let .text(text): insert(text)
        case let .emoji(emoji):
            let file = emoji.file
            let _ = account.postbox.transaction { $0.storeMediaIfNotPresent(media: file) }.start()
            insert(emoji.text.isEmpty ? "😀" : emoji.text, emoji: file)
        case let .sticker(file, silent), let .gif(file, silent): send(file, silent: silent, in: place, replyingTo: current.reply?.id)
        }
    }

    private func send(_ file: ClientStickerFile, silent: Bool, in place: PeerAndThreadId, replyingTo id: MessageId?) {
        let reply = id.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        history?.send([.message(text: "", attributes: silent ? [NotificationInfoMessageAttribute(flags: .muted)] : [], inlineStickers: [:], mediaReference: file.reference.abstract, threadId: place.threadId, replyToMessageId: reply,
                                replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: file.collection.map { [$0] } ?? [])])
        app.show(["picker": false])
        stickers?.disappear()
        draft { $0.reply = nil }
        app.focus("draft")
    }

    private func insert(_ text: String, emoji file: TelegramMediaFile? = nil) {
        app.focus("draft")
        composer.insert(text, emoji: file)
    }
}
