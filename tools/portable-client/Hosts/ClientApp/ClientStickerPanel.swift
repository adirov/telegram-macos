import CLoomHost
import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore

final class ClientStickerPanel {
    enum Pick {
        case text(String)
        case emoji(ClientStickerFile)
        case sticker(ClientStickerFile)
        case gif(ClientStickerFile)
    }

    static let prefix = "client-picked:"

    let screen: Screen
    private(set) var isPremium = false
    private var files: [String: ClientStickerFile] = [:]
    private var references: [String: FileMediaReference] = [:]
    private var target: Int?
    private var top = 0
    private let content = MetaDisposable()

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, media: ClientMedia, isOwnChat: @escaping () -> Bool, picked: @escaping (Pick) -> Void) throws {
        screen = try app.screen("client.picker", libraries: { _ in })
        screen.draw { [weak self] name, canvas, rect in
            guard name.hasPrefix(Self.prefix) else { return false }
            if let self, let file = self.reference(String(name.dropFirst(Self.prefix.count))) { media.draw(file, canvas, rect) }
            return true
        }
        screen.emitted = { [weak self] name, arguments in
            guard let self, let value = arguments.first else { return false }
            let file = value.asString.flatMap { self.files[$0] }
            switch name {
            case "jump": self.target = value.asInt.flatMap { $0 < 0 ? nil : $0 }
            case "text": picked(.text(value.asString ?? ""))
            case "emoji": if let file { picked(.emoji(file)) }
            case "sticker": if let file { picked(.sticker(file)) }
            case "gif": if let file { picked(.gif(file)) }
            case "tab": break
            default: return false
            }
            loom_host_redraw()
            return true
        }
        screen.settled = { [weak self] in self?.settle() ?? false }
        content.set((ClientStickerFeed.content(account, engine) |> map { content in
            (content.files, content.isPremium, ["emoji": content.values(content.emoji), "stickers": content.values(content.stickers), "gifs": content.values(content.gifs)] as [String: Value])
        } |> deliverOnMainQueue).start(next: { [weak self] files, isPremium, values in
            guard let self else { return }
            (self.files, self.isPremium) = (files, isPremium)
            self.references = self.references.filter { files[$0.key] != nil }
            self.screen.show(values.merging(["premium": .bool(isPremium), "free": .bool(isPremium || isOwnChat())]) { $1 })
        }))
    }

    deinit { content.dispose() }

    func restrict(_ header: ClientChatHeader, isOwnChat: Bool) {
        screen.show(["stickersNote": .string(header.stickersNote), "gifsNote": .string(header.gifsNote), "free": .bool(isPremium || isOwnChat)])
    }

    private func reference(_ id: String) -> FileMediaReference? {
        if let known = references[id] { return known }
        let made = files[id]?.reference
        references[id] = made
        return made
    }

    private func settle() -> Bool {
        guard let list = screen.scroller else { return false }
        var rows: Element?
        list.forEachDescendant { if rows == nil, $0.rowCount > 0 { rows = $0 } }
        guard let rows, rows.rowOffsets.count == rows.rowCount else { return false }
        var moved = false
        if let target {
            self.target = nil
            let offset = rows.rowOffsets.indices.contains(target) ? min(rows.rowOffsets[target], list.maxScrollOffset) : 0
            if abs(list.scrollOffset.y - offset) > 0.5 {
                (list.scrollOffset.y, moved) = (offset, true)
            }
        }
        let shown = rows.lazyIndex(atMain: list.scrollOffset.y + 1) ?? 0
        if shown != top {
            top = shown
            screen.show(["top": .int(shown)])
        }
        return moved
    }
}
