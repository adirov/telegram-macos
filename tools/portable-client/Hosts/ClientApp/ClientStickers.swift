import Foundation
import LoomCore
import Postbox
import TelegramCore

extension ClientLabels {
    func restriction(_ peer: Peer?, _ right: TelegramChatBannedRightsFlags, _ name: String) -> String {
        let key = "Channel.Persmission.Denied.\(name)."
        guard let channel = peer as? TelegramChannel else { return (peer as? TelegramGroup)?.hasBannedPermission(right) == true ? text(key + "DefaultRestrictedText") : "" }
        guard let (until, isPersonal) = channel.hasBannedPermission(right) else { return "" }
        guard isPersonal else { return text(key + "DefaultRestrictedText") }
        return until == 0 || until == Int32.max ? text(key + "Forever") : text(key + "Until", heading(until) + ", " + clock(until))
    }

    func obstacle(_ pick: ClientStickerPanel.Pick, _ header: ClientChatHeader, isEditing: Bool, isPremium: Bool, isOwnChat: Bool, now: Int32) -> String? {
        let note: String, file: ClientStickerFile
        switch pick {
        case .text: return nil
        case let .emoji(emoji): return emoji.isPremium && !isPremium && !isOwnChat ? text("EmojiPack.PremiumAlert").components(separatedBy: " [").first : nil
        case let .sticker(sticker): (note, file) = (header.stickersNote, sticker)
        case let .gif(gif): (note, file) = (header.gifsNote, gif)
        }
        if isEditing { return text("Chat.Edit.Attach.Error") }
        if !note.isEmpty { return note }
        if file.isPremium, !isPremium { return text("Stickers.Preview.Premium") }
        let left = header.isSlow ? header.slowUntil - now : 0
        return left > 0 ? text("Channel.SlowMode.ToolTip", String(left / 60), (left % 60 < 10 ? "0" : "") + String(left % 60)) : nil
    }
}

extension ClientMain {
    var isOwnChat: Bool { place?.peerId == account.peerId }

    func openStickers() {
        do {
            if stickers == nil {
                let made = try ClientStickerPanel(app, account: account, engine: engine, media: media, isOwnChat: { [weak self] in self?.isOwnChat == true }) { [weak self] in self?.pick($0) }
                stickers = made
                app.place(made.screen, "picker")
            }
            stickers?.restrict(header, isOwnChat: isOwnChat)
        } catch {
            Log.warn("\(error)")
            app.show(["picker": false])
        }
    }

    private func pick(_ pick: ClientStickerPanel.Pick) {
        guard let history, let place else { return }
        let current = drafts[place] ?? Draft()
        if let obstacle = labels.obstacle(pick, header, isEditing: current.edit != nil, isPremium: stickers?.isPremium == true, isOwnChat: isOwnChat, now: Int32(Date().timeIntervalSince1970)) {
            return app.ask(ClientDialog(text: obstacle, single: true)) { _ in }
        }
        switch pick {
        case let .text(text): insert(text)
        case let .emoji(emoji):
            let file = emoji.file
            let _ = account.postbox.transaction { $0.storeMediaIfNotPresent(media: file) }.start()
            insert(emoji.text.isEmpty ? "😀" : emoji.text, emoji: file)
        case let .sticker(file), let .gif(file):
            let reply = current.reply.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) }
            history.send([.message(text: "", attributes: [], inlineStickers: [:], mediaReference: file.reference.abstract, threadId: place.threadId, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil,
                                   bubbleUpEmojiOrStickersets: file.collection.map { [$0] } ?? [])])
            app.show(["picker": false])
            draft { $0.reply = nil }
            app.focus("draft")
        }
    }

    private func insert(_ text: String, emoji file: TelegramMediaFile? = nil) {
        app.focus("draft")
        composer.insert(text, emoji: file)
    }
}
