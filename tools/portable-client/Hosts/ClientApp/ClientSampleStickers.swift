import Foundation
import Postbox
import TelegramCore

enum ClientSampleStickers {
    static let files: [(id: Int64, file: String)] = [(8920, "sticker.webp"), (8921, "sticker.tgs"), (8922, "sticker.webm"), (8923, "thumbsup.tgs"), (8924, "diamond.tgs"), (8925, "emoji.webm"), (8926, "animation.mp4"), (8927, "animation.gif")]

    static let ducks = pack("Pond Life", 21, count: 34, ["🦆", "👍", "🙂"])
    static let shapes = pack("Paper Shapes", 22, count: 12, ["⭐️", "🎉"], premium: [2])
    static let gems = pack("Bright Gems", 23, count: 20, ["💎", "🎬"], emoji: true)
    static let crowns = pack("Crown Jewels", 24, count: 12, ["👑"], emoji: true, premium: Set(0 ..< 12))
    static let gifs = (0 ..< 7).map { (index: Int64) -> TelegramMediaFile in
        let size = index % 3 == 1 ? PixelDimensions(width: 64, height: 48) : PixelDimensions(width: 320, height: 180)
        return index % 3 == 1 ? file(9700 + index, "image/gif", 8927, [.Animated, .ImageSize(size: size)])
            : file(9700 + index, "video/mp4", 8926, [.Animated, .Video(duration: 4, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
    }

    private static func file(_ id: Int64, _ type: String, _ resource: Int64, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: resource), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: type, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private static func pack(_ title: String, _ id: Int64, count: Int, _ texts: [String], emoji: Bool = false, premium: Set<Int> = []) -> (id: ItemCollectionId, info: StickerPackCollectionInfo, items: [StickerPackItem]) {
        let place = ItemCollectionId(namespace: emoji ? Namespaces.ItemCollection.CloudEmojiPacks : Namespaces.ItemCollection.CloudStickerPacks, id: id), reference = StickerPackReference.id(id: id, accessHash: 1)
        let kinds: [(type: String, resource: Int64)] = emoji ? [("application/x-tgsticker", 8924), ("video/webm", 8925)] : [("application/x-tgsticker", 8921), ("application/x-tgsticker", 8923), ("image/webp", 8920), ("video/webm", 8922)]
        let items = (0 ..< count).map { index -> StickerPackItem in
            let kind = kinds[index % kinds.count], text = texts[index % texts.count], number = 9500 + id * 100 + Int64(index)
            let mark: TelegramMediaFileAttribute = emoji ? .CustomEmoji(isPremium: premium.contains(index), isSingleColor: false, alt: text, packReference: reference) : .Sticker(displayText: text, packReference: reference, maskData: nil)
            let source = file(number, kind.type, kind.resource, [.FileName(fileName: "sticker"), mark, .ImageSize(size: PixelDimensions(width: 512, height: 512))])
            return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: number), file: !emoji && premium.contains(index) ? locked(source) : source, indexKeys: [])
        }
        let info = StickerPackCollectionInfo(id: place, flags: emoji ? [.isEmoji] : [], accessHash: 1, title: title, shortName: "sample\(id)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: Int32(count))
        return (place, info, items)
    }

    private static func locked(_ file: TelegramMediaFile) -> TelegramMediaFile {
        let effect = TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: 512, height: 512), resource: CloudDocumentSizeMediaResource(datacenterId: 1, documentId: file.fileId.id, accessHash: 1, sizeSpec: "f", fileReference: nil))
        return TelegramMediaFile(fileId: file.fileId, partialReference: nil, resource: file.resource, previewRepresentations: [], videoThumbnails: [effect], immediateThumbnailData: nil, mimeType: file.mimeType, size: nil, attributes: file.attributes, alternativeRepresentations: [])
    }

    static func fill(_ transaction: Transaction) {
        func recent(_ file: TelegramMediaFile) -> OrderedItemListEntry? { CodableEntry(RecentMediaItem(file)).map { OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) } }
        transaction.replaceItemCollections(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollections: [ducks, shapes].map { ($0.id, $0.info, $0.items) })
        transaction.replaceItemCollections(namespace: Namespaces.ItemCollection.CloudEmojiPacks, itemCollections: [gems, crowns].map { ($0.id, $0.info, $0.items) })
        let drawn = ducks.items.map { $0.file._parse() }
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: drawn[1 ..< 5].compactMap(recent))
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: drawn[0 ..< 3].compactMap { file in
            CodableEntry(SavedStickerItem(file: file, stringRepresentations: [])).map { OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) }
        })
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: gifs.compactMap(recent))
        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji, items: ["👋", "👍", "🎉", "🙏"].compactMap { text in
            CodableEntry(RecentEmojiItem(.text(text))).map { OrderedItemListEntry(id: RecentEmojiItemId(text).rawValue, contents: $0) }
        })
    }
}
