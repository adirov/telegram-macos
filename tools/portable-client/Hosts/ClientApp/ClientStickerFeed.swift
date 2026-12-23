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

    init(_ source: TelegramMediaFile.Accessor, _ origin: Origin, collection: ItemCollectionId? = nil) { (self.source, self.origin, self.collection) = (source, origin, collection) }

    init(_ file: TelegramMediaFile, _ origin: Origin, collection: ItemCollectionId? = nil) { self.init(.init(file), origin, collection: collection) }

    var file: TelegramMediaFile { source._parse() }
    var isPremium: Bool { source.isCustomEmoji ? source.isPremiumEmoji : source.isPremiumSticker }
    var text: String { [source.customEmojiAlt, source.stickerDisplayText].lazy.compactMap { $0 }.first { !$0.isEmpty } ?? "" }
    var key: String { "\(source.fileId.namespace)_\(source.fileId.id)" }

    var reference: FileMediaReference {
        switch origin {
        case .recent: return .recentSticker(media: file)
        case .saved: return .savedSticker(media: file)
        case .gif: return .savedGif(media: file)
        case .emoji: return .customEmoji(media: file)
        case let .pack(pack): return .stickerPack(stickerPack: pack, media: file)
        }
    }

    var emojiValue: Value {
        ["id": .string(key), "customText": source.customEmojiAlt.map { .string($0) } ?? .null, "stickerText": source.customEmojiAlt == nil ? .string(text) : .null, "isAnimatedSticker": .bool(source.isAnimatedSticker),
         "isBundle": false, "isCustomEmoji": .bool(source.isCustomEmoji), "isPremium": .bool(source.isPremiumEmoji), "isTemplate": .bool(source.isCustomTemplateEmoji)]
    }
}

struct ClientEmojiContent {
    var fields: [String: Value] = [:]
    var files: [String: ClientStickerFile] = [:]

    mutating func add(_ file: ClientStickerFile) -> Value {
        files[file.key] = file
        return file.emojiValue
    }
}

enum ClientStickerFeed {
    static let segments: Value = {
        let excluded = Set(EmojiOrderingTable.excluded.split(separator: " "))
        return .list(EmojiOrderingTable.categories.enumerated().map { index, category in
            ["id": .int(index + 1), "glyphs": .list(category.split(separator: " ").filter { !excluded.contains($0) }.map { .string(String($0)) })]
        })
    }()

    static func emoji(_ postbox: Postbox) -> Signal<ClientEmojiContent, NoError> {
        let space = Namespaces.ItemCollection.CloudEmojiPacks, infos = PostboxViewKey.itemCollectionInfos(namespaces: [space]), recent = PostboxViewKey.orderedItemList(id: Namespaces.OrderedItemList.LocalRecentEmoji)
        return postbox.combinedView(keys: [infos, recent]) |> mapToSignal { view in
            let entries = (view.views[infos] as? ItemCollectionInfosView)?.entriesByNamespace[space] ?? [], used = ((view.views[recent] as? OrderedItemListView)?.items ?? []).compactMap { $0.contents.get(RecentEmojiItem.self)?.content }
            return postbox.transaction { transaction in
                var content = ClientEmojiContent(), texts: [Value] = [], animated: [Value] = []
                for item in used {
                    switch item {
                    case let .text(text): texts.append(.string(text))
                    case let .file(file): animated.append(content.add(ClientStickerFile(file, .emoji)))
                    }
                }
                let packs = entries.compactMap { entry -> Value? in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    let files = transaction.getItemCollectionItems(collectionId: entry.id).compactMap { ($0 as? StickerPackItem).map { ClientStickerFile($0.file, .emoji) } }
                    guard let first = files.first else { return nil }
                    let cover = LoomAppDataRecords.stickerPackThumbnail(info, topItem: nil).map { ClientStickerFile($0, .emoji) } ?? files.first { $0.source.fileId.id == info.thumbnailFileId } ?? first
                    content.files[cover.key] = cover
                    return ["id": .string(String(info.id.id)), "kind": "installed", "title": .string(info.title), "count": .int(files.count), "emojiPack": true, "hasPremium": .bool(files.contains { $0.isPremium }),
                            "hasCover": true, "cover": .string("emojiesFile:\(cover.key):0"), "items": .list(files.map { content.add($0) })]
                }
                content.fields = ["packs": .list(packs), "recentEmoji": .list(texts), "recentAnimated": .list(animated)]
                return content
            }
        }
    }
}

extension Value {
    static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
}

struct LoomUnreadChat: Equatable { let peerId: PeerId, topIndex: MessageIndex, unreadCount: Int32, isForum: Bool }

public enum LoomEmojiWindow {
    public typealias Keywords = (String, Bool) -> Signal<[String], NoError>
}

extension LoomAppDataRecords {
    static func stickerPackThumbnail(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?, preview: Bool = false) -> TelegramMediaFile? {
        guard let image = info.thumbnail else { return topItem?.file._parse() }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: info.id.id), partialReference: nil, resource: image.resource, previewRepresentations: [image], videoThumbnails: [], immediateThumbnailData: nil,
                                 mimeType: image.typeHint == .video ? "video/webm" : image.typeHint == .animated ? "application/x-tgsticker" : "image/webp", size: nil,
                                 attributes: [.FileName(fileName: "sticker"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)], alternativeRepresentations: [])
    }
}
