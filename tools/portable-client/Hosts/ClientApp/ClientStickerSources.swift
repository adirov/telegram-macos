import CLoomHost
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import Strings
import SwiftSignalKit
import TelegramCore

final class ClientStickerSources: LoomAppDataBackend {
    struct Facts: Equatable {
        var isDark = false
        var isOwnChat = false
        var stickers: Ban?
        var gifs: Ban?
    }

    struct Ban: Equatable {
        var until: Int32
        var isPersonal: Bool
    }

    static let inset = 56

    let hub = LoomAppDataHub()
    private(set) var isPremium = false
    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool
    private let language = ClientLanguage.system.identifier
    private let facts = ValuePromise(Facts(), ignoreRepeated: true)
    private let premium: Signal<Bool, NoError>
    private let watching = DisposableSet()
    private let searches = DisposableDict<String>()
    private lazy var keywords: LoomEmojiWindow.Keywords = { [engine, language] query, complete in
        engine.stickers.searchEmojiKeywords(inputLanguageCode: language, query: query.lowercased(), completeMatch: complete) |> map { items in
            var seen = Set<String>()
            return items.flatMap(\.emoticons).filter { seen.insert($0).inserted }
        }
    }
    private lazy var browser = LoomStickerBrowser(grid, (category: { [weak self] in self?.groups[$0] }, language: { [language] in language }, resolve: { [weak self] name, done in
        if let file = self?.file(name)?.file { done(file) }
    }), keywords)
    private var groups: [String: EmojiSearchCategories.Group] = [:]
    private var lookup: LoomStickerBrowser.Lookup?
    private var reference: ((String) -> StickerPackReference?)?
    private var emoji: [String: ClientStickerFile] = [:]
    private var found: [String: ClientStickerFile] = [:]
    private var gifs: [String: [String: TelegramMediaFile]] = [:]
    private var late: [String: TelegramMediaFile] = [:]
    private var asked = Set<String>()
    private var results: EmojiSearchContext?

    init(_ account: Account, engine: TelegramEngine, sample: Bool) {
        (self.account, self.engine, self.sample) = (account, engine, sample)
        premium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> map { $0?.isPremium == true } |> distinctUntilChanged
        watching.add((premium |> deliverOnMainQueue).start(next: { [weak self] in self?.isPremium = $0 }))
    }

    deinit {
        watching.dispose()
        searches.dispose()
    }

    func set(_ next: Facts) { facts.set(next) }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    func observePremium(_ update: @escaping (Bool) -> Void) -> () -> Void { (premium |> deliverOnMainQueue).start(next: update).dispose }

    private var grid: LoomStickerBrowser.Grid {
        (queue: Queue.mainQueue(), peer: .single(PeerId(0)), blocked: { false }, bind: { [weak self] lookup, reference, _ in
            guard let self else { return }
            (self.lookup, self.reference) = (lookup, reference)
            self.asked.removeAll()
            loom_host_redraw()
        }, activity: { _ in }, avatar: { _ in "" }, featured: { _, update in
            update(0, true, false)
            return {}
        }, categories: sample ? nil : .combinedChatStickers, icons: { [weak self] signal in
            signal |> deliverOnMainQueue |> map { categories in
                let groups = categories?.groups ?? []
                self?.groups = Dictionary(groups.map { (String($0.id), $0) }) { first, _ in first }
                return groups.map { ($0, "stickerPanel:g:\($0.id)") }
            }
        }, restriction: { [facts] update in
            (facts.get() |> map(\.stickers) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { update($0?.until, $0?.isPersonal == true, nil) }).dispose
        })
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        func run(_ values: Signal<Value, NoError>) -> () -> Void { (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose }
        switch request.fields {
        case .stickerGrid, .featuredState, .stickerRestriction, .stickerCategories: return browser.start(engine, request, emit)
        case .emojiWindow: return run(window())
        case let .emojiKeywords(query):
            guard !query.isEmpty else { return run(.single(.null)) }
            return run(keywords(query, false) |> delay(0.15, queue: .mainQueue()) |> map { ["query": .string(query), "values": .list($0.map { .string($0) })] })
        case let .emojiFound(query, values, tokens, remote): return run(search(query, values, tokens, remote: remote && !sample))
        case .savedGifs(true):
            return run(engine.loomReadOrderedMedia(listId: Namespaces.OrderedItemList.CloudRecentGifs, limit: .max) |> deliverOnMainQueue |> map { [weak self] entries in
                ["items": .list(self?.keep(entries.map { $0.media._parse() }, "recent", replacing: true) ?? [])]
            })
        case .savedGifs: return run(.single(["items": []]))
        case .gifRestriction: return run(facts.get() |> take(1) |> map { $0.gifs.map { ["untilDate": .int(Int($0.until)), "personal": .bool($0.isPersonal)] } ?? .null })
        case let .animatedEmoji(texts): return run(texts.isEmpty ? .single(["requested": [], "candidates": []]) : animated(texts))
        case let .config(key):
            return run(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { configuration in
                switch configuration.data?[key] {
                case let texts as [String]: return .list(texts.map { .string($0) })
                case let number as Double: return .int(Int(number))
                default: return .null
                }
            })
        default: return {}
        }
    }

    private func window() -> Signal<Value, NoError> {
        let categories: Signal<EmojiSearchCategories?, NoError> = sample ? .single(nil) : .single(nil) |> then(engine.stickers.emojiSearchCategories(kind: .emoji))
        return combineLatest(queue: .mainQueue(), ClientStickerFeed.emoji(account.postbox), facts.get(), premium, categories) |> map { [weak self] content, facts, isPremium, categories in
            self?.emoji = content.files
            let groups = (categories?.groups ?? []).map { group -> Value in ["id": .string(String(group.id)), "title": .string(group.title), "identifiers": .list(group.identifiers.map { .string($0) })] }
            let empty = ["messageEffects", "skins", "topics", "topReactions", "recentReactions", "statusDefaults", "recentStatus", "featuredStatus", "statusSearch", "gifts"].map { ($0, Value.list([])) }
            return .record(LoomRecord(content.fields.merging(empty) { $1 }.merging([
                "ready": true, "mode": "emoji", "isPremium": .bool(isPremium), "userIsPremium": .bool(isPremium), "ignorePremium": false, "isSelfChat": .bool(facts.isOwnChat), "isGlass": true, "showsGlassSurface": false,
                "dark": .bool(facts.isDark), "bottomInset": .int(Self.inset), "canDrag": false, "canSendLarge": false, "debugFocusFilter": false, "previewBudget": 0, "categories": .list(groups),
                "segments": ClientStickerFeed.segments, "timestamp": 0,
            ]) { $1 }))
        }
    }

    private func search(_ query: String, _ values: [String], _ tokens: [String], remote: Bool) -> Signal<Value, NoError> {
        guard !query.isEmpty || !values.isEmpty else { return .single(.null) }
        let own = account.postbox.transaction { transaction -> [TelegramMediaFile] in
            guard !tokens.isEmpty else { return [] }
            return transaction.searchItemCollection(namespace: Namespaces.ItemCollection.CloudEmojiPacks, query: .any(tokens.map { ValueBoxKey($0) })).compactMap { ($0 as? StickerPackItem)?.file._parse() }
        }
        let context = remote ? engine.stickers.emojiSearchContext(query: query.isEmpty ? nil : query, emoticon: values, inputLanguageCode: query.isEmpty ? "" : language) : nil
        let sets = remote && !query.isEmpty ? engine.stickers.searchEmojiSets(query: query) |> then(engine.stickers.searchEmojiSetsRemotely(query: query)) : .single(FoundStickerSets())
        let page: Signal<([TelegramMediaFile], Bool), NoError> = context.map { $0.state |> map { ($0.items, $0.isLoadingMore) } } ?? .single(([], false))
        return combineLatest(queue: .mainQueue(), own, page, .single(FoundStickerSets()) |> then(sets)) |> map { [weak self] own, page, sets in
            var content = ClientEmojiContent()
            func add(_ file: TelegramMediaFile) -> Value { content.add(ClientStickerFile(file, .emoji)) }
            let infos = sets.infos.compactMap { _, info, _, installed in (info as? StickerPackCollectionInfo).map { info -> Value in ["id": .string(String(info.id.id)), "title": .string(info.title), "installed": .bool(installed)] } }
            let entries = sets.entries.compactMap { entry in (entry.item as? StickerPackItem).map { item -> Value in ["pack": .string(String(entry.index.collectionId.id)), "item": add(item.file._parse())] } }
            let value: Value = ["query": .string(query), "values": .list(values.map { .string($0) }), "loading": .bool(page.1), "more": .bool(context != nil), "items": .list(page.0.map(add)), "local": .list((own + (self?.packed(values) ?? [])).map(add)),
                                "infos": .list(infos), "entries": .list(entries)]
            self?.results = context
            self?.found = content.files
            return value
        }
    }

    private func animated(_ texts: [String]) -> Signal<Value, NoError> {
        engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> deliverOnMainQueue |> map { [weak self] result in
            guard case let .result(_, items, _) = result else { return ["requested": .list(texts.map { .string($0) }), "candidates": []] }
            let known = Set(texts), files = items.map { ClientStickerFile($0.file, .pack(.animatedEmoji)) }.filter { known.contains($0.text) }
            self?.late.merge(files.map { ("emojiesFile:\($0.key):0", $0.file) }) { $1 }
            return ["requested": .list(texts.map { .string($0) }), "candidates": .list(files.map { ["id": .string($0.key), "media": .string("emojiesFile:\($0.key):0"), "stickerText": .string($0.text)] })]
        }
    }

    private func keep(_ files: [TelegramMediaFile], _ feed: String, replacing: Bool) -> [Value] {
        var known = replacing ? [:] : gifs[feed] ?? [:], items: [Value] = []
        for file in files {
            let id = "\(file.fileId.namespace)_\(file.fileId.id)"
            known[id] = file
            items.append(["id": .string(id), "file": true, "type": "gif", "hasPhoto": false, "hasMedia": true])
        }
        gifs[feed] = known
        return items
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        func remove(_ id: MemoryBuffer) { let _ = account.postbox.transaction { $0.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji, itemId: id) }.start() }
        switch request.fields {
        case .searchStickers, .cancelStickerSearch, .retainStickerSearch, .favoriteSticker, .unfavoriteSticker, .removeRecentSticker: browser.perform(engine, request, call)
        case .clearRecentStickers: let _ = engine.stickers.clearRecentlyUsedStickers().start()
        case .moreEmoji: results?.loadMore()
        case let .forgetEmoji(text): remove(RecentEmojiItemId(text).rawValue)
        case let .forgetAnimatedEmoji(id): if let file = emoji[id] { remove(RecentEmojiItemId(file.source.fileId).rawValue) }
        case let .setGifSaved(id, isSaved):
            guard let file = gif(id) else { return }
            let _ = (isSaved ? addSavedGif(postbox: account.postbox, fileReference: .savedGif(media: file)) : removeSavedGif(postbox: account.postbox, mediaId: file.fileId)).start()
        case let .cancelGifSearch(feed): feed.isEmpty ? gifs.keys.forEach { searches.set(nil, forKey: $0) } : searches.set(nil, forKey: feed)
        case let .searchGifs(event, feed, query, cursor, generation, seconds):
            let pages = sample ? .single(nil) : engine.stickers.searchGifs(query: query, nextOffset: cursor) |> delay(seconds, queue: .mainQueue())
            searches.set((pages |> then(.single(nil)) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] page in
                let files = (page?.results ?? []).compactMap { result -> TelegramMediaFile? in
                    if case let .internalReference(item) = result { return item.file }
                    return nil
                }
                let items = self?.keep(files, feed, replacing: cursor.isEmpty) ?? []
                call.send(event, [.string(feed), .string(query), .string(cursor), .int(generation), .list(items), .string(page?.nextOffset ?? "")])
            }), forKey: feed)
        default: Log.note("no action: \(request.operation)")
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        func space(_ kind: String) -> Int32 { kind == "emoji" ? Namespaces.ItemCollection.CloudEmojiPacks : Namespaces.ItemCollection.CloudStickerPacks }
        func finish<T>(_ signal: Signal<T, NoError>) { let _ = (signal |> deliverOnMainQueue).start(completed: { call.reply(.null) }) }
        switch request.fields {
        case let .installSet(id):
            guard let install = browser.install(engine, id) else { return call.fail("pack") }
            let _ = (install |> deliverOnMainQueue).start(next: { call.reply(.string($0)) }, completed: { call.reply(.null) })
        case let .removeStickerPack(kind, id, archives):
            guard let id = Int64(id) else { return call.fail("invalid") }
            finish(engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: space(kind), id: id), option: archives == true ? .archive : .delete))
        case let .reorderStickerPacks(kind, ids): finish(engine.loomReorderStickerPacks(namespace: space(kind), ids: ids.compactMap { Int64($0.text) }))
        default: call.fail("unsupported")
        }
    }

    private func packed(_ texts: [String]) -> [TelegramMediaFile] {
        let texts = Set(texts)
        return emoji.values.filter { texts.contains($0.text) }.sorted { $0.source.fileId.id < $1.source.fileId.id }.map(\.file)
    }

    private func gif(_ id: String) -> TelegramMediaFile? { gifs.values.lazy.compactMap { $0[id] }.first }

    func emoji(_ id: String) -> ClientStickerFile? { emoji[id] ?? found[id] }

    func file(_ name: String) -> ClientStickerFile? {
        let parts = name.components(separatedBy: ":")
        switch parts.first {
        case "gif": return gif(parts[1]).map { ClientStickerFile($0, .gif) }
        case "emojiesFile": return emoji(parts[1]) ?? late[name].map { ClientStickerFile($0, .emoji) }
        case "emojiesCat": return inline(name, Int64(parts[1]))
        case "stickerPanel" where parts.count == 3: return inline(name, Int64(parts[2]))
        case "stickerPanel" where parts.count == 4: return sticker(name, parts)
        default: return nil
        }
    }

    private func sticker(_ name: String, _ parts: [String]) -> ClientStickerFile? {
        let section = parts[2], pack = section.components(separatedBy: ".").last ?? "", ids = pack.split(separator: "_").compactMap { Int64($0) }
        let origin: ClientStickerFile.Origin
        if section == "saved" { origin = .saved } else { origin = reference?(pack).map { .pack($0) } ?? .recent }
        let collection = section.hasPrefix("pack.") && ids.count == 2 ? ItemCollectionId(namespace: Int32(clamping: ids[0]), id: ids[1]) : nil
        if let file = late[name] { return ClientStickerFile(file, origin, collection: collection) }
        guard let asset = lookup?(parts[1], section, parts[3]) else { return nil }
        if let file = asset.file { return ClientStickerFile(file, origin, collection: collection) }
        if let id = asset.emoji { return inline(name, id) }
        if let pending = asset.pending { wait(name, pending) }
        return nil
    }

    private func inline(_ name: String, _ id: Int64?) -> ClientStickerFile? {
        if let file = late[name] { return ClientStickerFile(file, .emoji) }
        if let id { wait(name, engine.stickers.resolveInlineStickers(fileIds: [id]) |> map { $0[id] }) }
        return nil
    }

    private func wait(_ name: String, _ file: Signal<TelegramMediaFile?, NoError>) {
        guard asked.insert(name).inserted else { return }
        watching.add((file |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, let file else { return }
            self.late[name] = file
            loom_host_redraw()
        }))
    }
}
