import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientStickerFile {
    enum Origin { case recent, saved, gif, emoji, pack(StickerPackReference) }

    let source: TelegramMediaFile.Accessor
    let origin: Origin
    var collection: ItemCollectionId?

    var file: TelegramMediaFile { source._parse() }
    var isPremium: Bool { source.isCustomEmoji ? source.isPremiumEmoji : source.isPremiumSticker }
    var text: String { [source.customEmojiAlt, source.stickerDisplayText].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? "" }

    var reference: FileMediaReference {
        switch origin {
        case .recent: return .recentSticker(media: file)
        case .saved: return .savedSticker(media: file)
        case .gif: return .savedGif(media: file)
        case .emoji: return .customEmoji(media: file)
        case let .pack(pack): return .stickerPack(stickerPack: pack, media: file)
        }
    }
}

struct ClientStickerItem {
    let id: String
    var text = ""
    var file: ClientStickerFile?

    init(text: String) { (id, self.text) = (text, text) }

    init(_ file: ClientStickerFile) { (id, text, self.file) = (String(file.source.fileId.id), file.text, file) }

    var value: Value { ["id": .string(id), "text": .string(text), "custom": .bool(file != nil), "premium": .bool(file?.isPremium == true)] }
}

struct ClientStickerSection {
    let id: String
    let kind: String
    var title = ""
    var cover: ClientStickerItem?
    let items: [ClientStickerItem]

    var value: Value { ["id": .string(id), "kind": .string(kind), "title": .string(title), "media": .string(cover?.id ?? ""), "items": .list(items.map(\.value))] }
}

struct ClientStickerContent {
    var emoji: [ClientStickerSection] = []
    var stickers: [ClientStickerSection] = []
    var gifs: [ClientStickerSection] = []
    var isPremium = false

    var files: [String: ClientStickerFile] {
        var files: [String: ClientStickerFile] = [:]
        for section in emoji + stickers + gifs {
            for item in section.items + [section.cover].compactMap({ $0 }) {
                if let file = item.file, files[item.id] == nil { files[item.id] = file }
            }
        }
        return files
    }

    func values(_ sections: [ClientStickerSection]) -> Value { .list(sections.map(\.value)) }
}

enum ClientStickerFeed {
    typealias Lists = [Int32: [OrderedItemListEntry]]

    private static let queue = Queue(name: "client-stickers", qos: .userInitiated)
    private static let kinds = ["smiles", "animals", "food", "activity", "travel", "objects", "symbols", "flags"]

    static let standard: [ClientStickerSection] = {
        let excluded = Set(EmojiOrderingTable.excluded.split(separator: " "))
        return zip(kinds, EmojiOrderingTable.categories).map { kind, category in
            ClientStickerSection(id: kind, kind: kind, items: category.split(separator: " ").filter { !excluded.contains($0) }.map { ClientStickerItem(text: String($0)) })
        }
    }()

    static func content(_ account: Account, _ engine: TelegramEngine) -> Signal<ClientStickerContent, NoError> {
        let ids = [Namespaces.OrderedItemList.LocalRecentEmoji, Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudSavedStickers, Namespaces.OrderedItemList.CloudRecentGifs]
        let lists = account.postbox.combinedView(keys: ids.map { .orderedItemList(id: $0) }) |> map { view -> Lists in
            ids.reduce(into: Lists()) { $0[$1] = (view.views[.orderedItemList(id: $1)] as? OrderedItemListView)?.items ?? [] }
        }
        let premium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> map { $0?.isPremium == true } |> distinctUntilChanged
        return combineLatest(queue: queue, lists, packs(account.postbox), premium) |> map { lists, packs, premium in
            func files(_ id: Int32) -> [ClientStickerFile] { (lists[id] ?? []).compactMap { file($0, id) } }
            func section(_ kind: String, _ id: Int32) -> [ClientStickerSection] {
                let items = files(id).map(ClientStickerItem.init)
                return items.isEmpty ? [] : [ClientStickerSection(id: kind, kind: kind, items: items)]
            }
            let recent = (lists[Namespaces.OrderedItemList.LocalRecentEmoji] ?? []).compactMap(emoji)
            return ClientStickerContent(
                emoji: (recent.isEmpty ? [] : [ClientStickerSection(id: "recent", kind: "recent", items: recent)]) + standard + packs.filter { $0.isEmoji }.map(\.section),
                stickers: section("saved", Namespaces.OrderedItemList.CloudSavedStickers) + section("recent", Namespaces.OrderedItemList.CloudRecentStickers) + packs.filter { !$0.isEmoji }.map(\.section),
                gifs: section("gifs", Namespaces.OrderedItemList.CloudRecentGifs), isPremium: premium)
        }
    }

    private static func emoji(_ entry: OrderedItemListEntry) -> ClientStickerItem? {
        switch entry.contents.get(RecentEmojiItem.self)?.content {
        case let .text(text): return ClientStickerItem(text: text)
        case let .file(file): return ClientStickerItem(ClientStickerFile(source: .init(file), origin: .emoji))
        case nil: return nil
        }
    }

    private static func file(_ entry: OrderedItemListEntry, _ list: Int32) -> ClientStickerFile? {
        if list == Namespaces.OrderedItemList.CloudSavedStickers { return entry.contents.get(SavedStickerItem.self).map { ClientStickerFile(source: $0.file, origin: .saved) } }
        return entry.contents.get(RecentMediaItem.self).map { ClientStickerFile(source: $0.media, origin: list == Namespaces.OrderedItemList.CloudRecentGifs ? .gif : .recent) }
    }

    private static func packs(_ postbox: Postbox) -> Signal<[(isEmoji: Bool, section: ClientStickerSection)], NoError> {
        let spaces = [Namespaces.ItemCollection.CloudStickerPacks, Namespaces.ItemCollection.CloudEmojiPacks], key = PostboxViewKey.itemCollectionInfos(namespaces: spaces)
        return postbox.combinedView(keys: [key]) |> mapToSignal { view in
            let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace ?? [:]
            return postbox.transaction { transaction in
                spaces.flatMap { space in
                    (entries[space] ?? []).compactMap { entry -> (isEmoji: Bool, section: ClientStickerSection)? in
                        guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                        let items = transaction.getItemCollectionItems(collectionId: entry.id).compactMap { ($0 as? StickerPackItem)?.file }.filter { $0.fileId.namespace != Namespaces.Media.LocalFile }
                        guard !items.isEmpty else { return nil }
                        return (space == Namespaces.ItemCollection.CloudEmojiPacks, section(info, items))
                    }
                }
            }
        }
    }

    static func section(_ info: StickerPackCollectionInfo, _ files: [TelegramMediaFile.Accessor]) -> ClientStickerSection {
        let origin = ClientStickerFile.Origin.pack(.id(id: info.id.id, accessHash: info.accessHash))
        let items = files.map { ClientStickerItem(ClientStickerFile(source: $0, origin: origin, collection: info.id)) }
        let cover = info.thumbnail.map { ClientStickerItem(ClientStickerFile(source: .init(thumbnail(info, $0)), origin: origin)) }
        return ClientStickerSection(id: "pack\(info.id.namespace).\(info.id.id)", kind: "pack", title: info.title, cover: cover ?? items.first { $0.file?.source.fileId.id == info.thumbnailFileId } ?? items.first, items: items)
    }

    private static func thumbnail(_ info: StickerPackCollectionInfo, _ image: TelegramMediaImageRepresentation) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: info.id.id), partialReference: nil, resource: image.resource, previewRepresentations: [image], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: image.typeHint == .video ? "video/webm" : image.typeHint == .animated ? "application/x-tgsticker" : "image/webp", size: nil,
                          attributes: [.FileName(fileName: "sticker"), .Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
    }
}
