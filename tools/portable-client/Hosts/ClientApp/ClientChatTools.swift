import LoomCore
import Postbox
import TelegramCore

final class ClientChatTools {
    private let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let menus: ClientMenus
    private let place: PeerAndThreadId
    private let pins: ClientPins
    private let reveal: (MessageId) -> Void
    private var search: ClientChatSearch?

    init(_ app: ClientApp, account: Account, engine: TelegramEngine, labels: ClientLabels, menus: ClientMenus, media: ClientMedia, history: ClientHistory) throws {
        (self.app, self.account, self.engine, self.menus, place) = (app, account, engine, menus, history.place)
        reveal = { [weak history] in history?.reveal($0) }
        app.show(ClientChatSearch.closed)
        pins = try ClientPins(app, account: account, engine: engine, labels: labels, menus: menus, media: media, place: place, reveal: reveal)
        history.looked = { [weak pins] in pins?.look($0) }
    }

    func seek() {
        if search == nil { search = ClientChatSearch(app, menus: menus, feed: ClientSearchFeed(account, engine: engine, sample: app.sample), place: place, reveal: reveal) }
        app.focus(ClientChatSearch.field)
    }

    func handle(_ name: String, _ text: String) -> Bool {
        switch name {
        case "seekOpened": seek()
        case "seekClosed":
            search = nil
            app.show(ClientChatSearch.closed)
        default: return search?.handle(name, text) == true
        }
        return true
    }
}

final class ClientMenuAnswer {
    private var call: LoomCall?

    init(_ call: LoomCall) { self.call = call }

    deinit { call?.reply(.null) }

    func send(_ pick: Value) {
        call?.reply(pick)
        call = nil
    }
}
