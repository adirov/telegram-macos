import CLoomHost
import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

final class ClientStickerPanel {
    enum Pick {
        case text(String)
        case emoji(ClientStickerFile)
        case sticker(ClientStickerFile, silent: Bool)
        case gif(ClientStickerFile, silent: Bool)
    }

    static let tabs = ["emoji", "stickers", "gifs"]
    private static let documents = ["emoji": "entertainment.emojies", "stickers": "entertainment.stickers", "gifs": "entertainment.gifs"]
    private static let page = "entertainment.page:"
    private static let choices: Set<String> = ["remove", "removeRecent", "favorite", "unfavorite", "silent", "save"]
    private static let attempts = 6

    let screen: Screen
    let sources: ClientStickerSources
    private(set) var pages: [String: Screen] = [:]
    private var selected = 0
    var tab: String { Self.tabs[selected] }
    private var facts = ClientStickerSources.Facts()
    private var targets: [String: (id: String, left: Int, done: ((CGFloat) -> Void)?)] = [:]
    private var offsets: [String: CGFloat] = [:]
    private var wanted: [String: String] = [:]
    private var premium: ClientStickerFile?
    private let picked: (Pick) -> Void

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, media: ClientMedia, labels: ClientLabels, picked: @escaping (Pick) -> Void) throws {
        self.picked = picked
        sources = ClientStickerSources(account, engine: engine, sample: app.sample)
        screen = try app.screen("entertainment.panel", background: "#00000000") { _ in }
        screen.bleed = 24
        for (tab, id) in Self.documents {
            let state: [String: Value] = tab == "emoji" ? ["menuPanel": true] : ["mode": "common", "menuPanel": true, "bottomInset": .int(ClientStickerSources.inset)]
            let made = try app.screen(id, background: "#00000000", state: state, backend: { [sources] in $0 == .account ? sources : nil }) { [weak self, weak app] in self?.extend($0, tab, app, labels) }
            made.draw { [weak self] name, canvas, rect in self?.draw(name, media, canvas, rect) ?? false }
            made.resized = { [weak made] in made?.show(["width": .double(Double($0.width))]) }
            made.settled = { [weak self] in self?.settle(tab) ?? false }
            made.emitted = { [weak self] in self?.handle($0, $1) ?? false }
            pages[tab] = made
        }
        screen.embedded = { [weak self] in $0.hasPrefix(Self.page) ? self?.pages[String($0.dropFirst(Self.page.count))] : nil }
        screen.draw { [weak self] name, canvas, rect in
            guard name == "premiumSticker", let file = self?.premium else { return false }
            media.draw(file.reference, canvas, rect)
            return true
        }
        screen.emitted = { [weak self] in self?.handle($0, $1) ?? false }
        screen.repainted = { [weak self] in self?.follow() }
        follow()
    }

    private func follow() {
        let palette = screen.type.palette, ink = palette.ink(.token("background"), "background")
        facts.isDark = palette.isDark
        sources.set(facts)
        screen.show(["data": ["tabs": .list(Self.tabs.map { .string($0) }), "backing": ["red": .double(ink.r), "green": .double(ink.g), "blue": .double(ink.b)], "overrideDark": .null, "dark": .bool(facts.isDark)]])
    }

    func restrict(_ header: ClientChatHeader, isOwnChat: Bool) {
        (facts.stickers, facts.gifs, facts.isOwnChat) = (header.stickersBan, header.gifsBan, isOwnChat)
        sources.set(facts)
        pages["gifs"]?.send("chatUpdated")
    }

    func appear() {
        preview(nil)
        pages[tab]?.send("willAppear")
    }

    func disappear() { pages[tab]?.send("willDisappear") }

    func preview(_ file: ClientStickerFile?) {
        premium = file
        guard let file else { return screen.show(["premium": .null]) }
        let size = file.source.dimensions.map { size -> Value in ["width": .int(Int(size.width)), "height": .int(Int(size.height))] }
        screen.show(["premium": ["sticker": "premiumSticker", "effect": "", "dark": .bool(facts.isDark), "stickerDimensions": size ?? .null, "effectDimensions": .null]])
    }

    private func handle(_ name: String, _ arguments: [Value]) -> Bool {
        let text = arguments.first?.asString ?? ""
        switch name {
        case "show": if let index = Self.tabs.firstIndex(of: text) { screen.send("pick", [.int(index)]) }
        case "selected": select(arguments.first?.asInt ?? selected)
        case "scrollUp": pages[text]?.send("scrollup")
        case "scrollToTop": targets["gifs"] = ("grid", Self.attempts, nil)
        case "closePremium": preview(nil)
        case "sendMedia": if let file = sources.file("gif:" + text) { picked(.gif(file, silent: arguments.count > 1 && arguments[1].isTruthy)) }
        case "paging", "attach", "activate", "deactivate", "showPages", "hidePages", "sectionChrome", "visibility", "retainMedia", "pinMenu", "closePicker", "peek", "dragMedia": break
        default: return false
        }
        loom_host_redraw()
        return true
    }

    private func select(_ index: Int) {
        guard index != selected, Self.tabs.indices.contains(index) else { return }
        pages[tab]?.send("willDisappear")
        selected = index
        appear()
    }

    private func draw(_ name: String, _ media: ClientMedia, _ canvas: Canvas, _ rect: CGRect) -> Bool {
        guard ["emojies", "stickerPanel:", "gif:"].contains(where: name.hasPrefix) else { return false }
        let panel = screen.placement.area(CGRect(origin: .zero, size: screen.size)).rect
        if canvas.t.area(rect).rect.intersects(panel), let file = sources.file(name) { media.draw(file.reference, canvas, rect) }
        return true
    }

    private func extend(_ libraries: LoomLibraries, _ tab: String, _ app: ClientApp?, _ labels: ClientLabels) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        libraries.implement("app.fullDate") { .string($0.first?.asInt.map { labels.heading(Int32($0)) + ", " + labels.clock(Int32($0)) } ?? "") }
        libraries.implementAction("ui.focus") { [weak self] arguments, _ in
            self?.wanted[tab] = text(arguments, 0)
            loom_host_redraw()
        }
        libraries.implementAction("ui.menu") { [weak app] arguments, call in
            app?.choose(ClientMenus.kept(arguments.count > 1 ? arguments[1].asList ?? [] : [], Self.choices)) { call.send(text(arguments, 0), [$0]) }
        }
        libraries.implementAction("ui.toast") { [weak app] arguments, _ in app?.toast(text(arguments, 0).components(separatedBy: " [").first ?? "") }
        libraries.implementAction("scroll.to") { [weak self] arguments, _ in
            self?.targets[tab] = (text(arguments, 0), Self.attempts, nil)
            loom_host_redraw()
        }
        libraries.implementAction("emojiPanel.insertEmoji") { [weak self] arguments, _ in self?.picked(.text(text(arguments, 0))) }
        libraries.implementAction("emojiPanel.insertCustomEmoji") { [weak self] arguments, _ in
            if let self, let file = self.sources.emoji(text(arguments, 0)) { self.picked(.emoji(file)) }
        }
        libraries.implementAction("stickerPanel.sendSticker") { [weak self] arguments, _ in
            if let self, let file = self.sources.file(text(arguments, 0)) { self.picked(.sticker(file, silent: arguments.count > 2 && arguments[2].isTruthy)) }
        }
        libraries.implementAction("stickerPanel.previewPremiumSticker") { [weak self] arguments, _ in self?.preview(self?.sources.file(text(arguments, 0))) }
        libraries.implementAction("stickerPanel.mediaToTop") { [weak self] _, _ in
            self?.targets[tab] = ("grid", Self.attempts, nil)
            loom_host_redraw()
        }
        libraries.implementAction("stickerPanel.scrollMedia") { [weak self] arguments, call in
            let request = arguments.count > 2 ? arguments[2] : .null
            self?.targets[tab] = (text(arguments, 0), Self.attempts, { call.send(text(arguments, 3), [request, .double(Double($0))]) })
            loom_host_redraw()
        }
        libraries.implementSource("stickerPanel.mediaReleased") { _, _, emit in
            emit(["active": false])
            return {}
        }
        libraries.implementSource("stickerPanel.mediaViewport") { [weak self] arguments, _, emit in
            emit(self?.viewport(tab, withOffset: arguments.count > 1 && arguments[1].isTruthy) ?? .null)
            return {}
        }
    }

    private func viewport(_ tab: String, withOffset: Bool) -> Value? {
        guard offsets[tab] != nil, let list = pages[tab]?.scroller, let rows = Self.rows(list), let index = rows.lazyIndex(atMain: list.scrollOffset.y - Self.top(of: rows, in: list) + 1), let row = rows.lazyRows?[index] else { return nil }
        return ["key": row.key, "offset": withOffset ? .double(Double(list.scrollOffset.y)) : .null]
    }

    private static func rows(_ list: Element) -> Element? {
        var found: Element?
        list.forEachDescendant { if found == nil, $0.rowCount > 0 { found = $0 } }
        return found
    }

    private static func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private static func top(of element: Element, in list: Element) -> CGFloat {
        var top: CGFloat = 0, next: Element? = element
        while let e = next, e !== list {
            if let parent = e.parent, parent.isLazy, let index = parent.lazyRows?.firstIndex(where: { $0 === e }), parent.rowOffsets.indices.contains(index) {
                top += parent.rowOffsets[index]
            } else if !e.kind.isTransparent {
                top += e.frame.minY
            }
            next = e.parent
        }
        return top
    }

    private func settle(_ tab: String) -> Bool {
        guard let page = pages[tab] else { return false }
        if let field = wanted.removeValue(forKey: tab) { _ = page.focus(on: field) }
        guard let list = page.scroller else { return false }
        var moved = false
        if var target = targets[tab], let element = Self.element(target.id, in: page.root) ?? page.realized(target.id) {
            let offset = element === list ? 0 : min(max(0, Self.top(of: element, in: list)), list.maxScrollOffset)
            if abs(list.scrollOffset.y - offset) > 0.5 { (list.scrollOffset.y, moved) = (offset, true) }
            target.left -= 1
            if moved, target.left > 0 {
                targets[tab] = target
            } else {
                targets[tab] = nil
                target.done?(offset)
            }
            loom_host_redraw()
        }
        if offsets[tab] != list.scrollOffset.y {
            offsets[tab] = list.scrollOffset.y
            page.show(["offset": .double(Double(list.scrollOffset.y))])
        }
        return moved
    }
}
