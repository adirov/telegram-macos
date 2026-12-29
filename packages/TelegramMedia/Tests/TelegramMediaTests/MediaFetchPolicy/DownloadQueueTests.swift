import AccountTestSupport
import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import XCTest

final class DownloadQueueTests: XCTestCase {
    func testFailedDownloadLeavesTheQueueAndTheNextOneStarts() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && first.status == .Fetching(isActive: true, progress: 0) && second.status == .Fetching(isActive: false, progress: 0) })

            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) })
            XCTAssertTrue(waitUntil { downloads.queued == [2] })

            downloads.finish(1)
            XCTAssertTrue(waitUntil { second.status == .Local && downloads.queued.isEmpty })
            XCTAssertEqual(first.status, .Remote(progress: 0))
            XCTAssertEqual(downloads.requested, [1, 2])

            let again = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { again.status == .Local && first.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testFailedAutomaticDownloadIsNotRepeated() throws {
        try withDownloads { downloads in
            let automatic = downloads.start(file: 1, message: 1, userInitiated: false)
            let next = downloads.start(file: 2, message: 2, userInitiated: false)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.fail(1)
            XCTAssertTrue(waitUntil { automatic.status == .Remote(progress: 0) && next.status == .Remote(progress: 0) })
            automatic.fetch.dispose()
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 2 })
        }
    }

    func testFailedFullDownloadAfterUpgradingActivePartialDownload() throws {
        try withDownloads { downloads in
            let partial = downloads.start(file: 1, message: 1, userInitiated: false, ranges: IndexSet(integersIn: 0 ..< 1024))
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            let top = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            let full = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.fail(2)
            XCTAssertTrue(waitUntil { downloads.queued == [2] && partial.status == .Remote(progress: 0) && full.status == .Remote(progress: 0) })
            XCTAssertEqual(top.status, .Fetching(isActive: true, progress: 0))
        }
    }

    func testFinishedAndCancelledDownloadsLetTheNextOneStart() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            let third = downloads.start(file: 3, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.finish(0)
            XCTAssertTrue(waitUntil { first.status == .Local && downloads.requested == [1, 2] })

            downloads.cancel(file: 2, message: 2)
            XCTAssertTrue(waitUntil { second.status == .Remote(progress: 0) && downloads.requested == [1, 2, 3] && downloads.queued == [3] })
            downloads.fail(1)
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.queued != [3] || downloads.requested.count != 3 })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { third.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testPausedDownloadStaysQueuedAndCanFailAfterResume() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 2, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.pause(file: 1, true)
            XCTAssertTrue(waitUntil { first.status == .Paused(progress: 0) && downloads.requested == [1, 2] && downloads.queued == [1, 2] })
            downloads.fail(0)
            XCTAssertFalse(waitUntil(timeout: 0.5) { first.status != .Paused(progress: 0) || downloads.queued != [1, 2] })

            downloads.finish(1)
            XCTAssertTrue(waitUntil { second.status == .Local && downloads.queued == [1] })
            XCTAssertEqual(first.status, .Paused(progress: 0))
            downloads.pause(file: 1, false)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.fail(2)
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && downloads.queued.isEmpty })
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 3 })
        }
    }

    func testFileQueuedFromTwoMessagesIsTriedOncePerMessage() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 1, message: 2)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2] })
            downloads.fail(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 1] && downloads.queued == [2] })
            downloads.fail(1)
            XCTAssertTrue(waitUntil { downloads.queued.isEmpty })
            XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && second.status == .Remote(progress: 0) })
            XCTAssertFalse(waitUntil(timeout: 0.5) { downloads.requested.count != 2 })
        }
    }

    func testCancellingAFileQueuedFromTwoMessagesStopsBothAndFreesTheQueue() throws {
        let cancels: [(Downloads) -> Void] = [
            { $0.cancel(file: 1, message: 1) },
            { $0.cancel(file: 1, message: 2) },
            { $0.cancel(file: 1) }
        ]
        for cancel in cancels {
            try withDownloads { downloads in
                let first = downloads.start(file: 1, message: 1)
                let second = downloads.start(file: 1, message: 2)
                let next = downloads.start(file: 2, message: 3)
                XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2, 3] })
                cancel(downloads)
                XCTAssertTrue(waitUntil { downloads.requested == [1, 2] && downloads.queued == [3] })
                XCTAssertTrue(waitUntil { first.status == .Remote(progress: 0) && second.status == .Remote(progress: 0) })
                downloads.finish(1)
                XCTAssertTrue(waitUntil { next.status == .Local && downloads.queued.isEmpty })

                let again = downloads.start(file: 1, message: 2)
                XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
                downloads.finish(2)
                XCTAssertTrue(waitUntil { again.status == .Local && downloads.queued.isEmpty })
            }
        }
    }

    func testPausingAFileQueuedFromTwoMessagesPausesBothUntilResume() throws {
        try withDownloads { downloads in
            let first = downloads.start(file: 1, message: 1)
            let second = downloads.start(file: 1, message: 2)
            let next = downloads.start(file: 2, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] && downloads.queued == [1, 2, 3] })
            downloads.pause(file: 1, true)
            XCTAssertTrue(waitUntil { first.status == .Paused(progress: 0) && second.status == .Paused(progress: 0) })
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.finish(1)
            XCTAssertTrue(waitUntil { next.status == .Local && downloads.queued == [1, 2] })

            downloads.pause(file: 1, false)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { first.status == .Local && second.status == .Local && downloads.queued.isEmpty })
        }
    }

    func testAFileRemovedFromTheCacheCanBeDownloadedAgainFromTheSameRows() throws {
        try withDownloads { downloads in
            let rows = [downloads.start(file: 1, message: 1), downloads.start(file: 1, message: 2)], other = downloads.start(file: 2, message: 3)
            XCTAssertTrue(waitUntil { downloads.requested == [1] })
            downloads.finish(0)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2] })
            downloads.finish(1)
            XCTAssertTrue(waitUntil { (rows + [other]).allSatisfy { $0.status == .Local } && downloads.queued.isEmpty })

            downloads.remove(file: 1)
            XCTAssertTrue(waitUntil { rows.allSatisfy { $0.status == .Remote(progress: 0) } })
            XCTAssertEqual(other.status, .Local)
            XCTAssertEqual(downloads.requested, [1, 2])

            let again = downloads.start(file: 1, message: 1)
            XCTAssertTrue(waitUntil { downloads.requested == [1, 2, 1] })
            downloads.finish(2)
            XCTAssertTrue(waitUntil { (rows + [again]).allSatisfy { $0.status == .Local } })
        }
    }

    func testAFinishedDownloadIsRememberedWithItsMessage() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        let downloads = Downloads(engine: chats.engine, peerId: chats.open.id.peerId)
        let row = downloads.start(file: 1, message: chats.open.id.id)
        XCTAssertTrue(waitUntil { downloads.requested == [1] })
        XCTAssertTrue(try read(chats.engine.resources.recentDownloadItems()).isEmpty)
        downloads.finish(0)
        XCTAssertTrue(waitUntil { row.status == .Local })
        XCTAssertTrue(waitUntil { (try? read(chats.engine.resources.recentDownloadItems()))?.map(\.message.id) == [chats.open.id] })
    }

    private func withDownloads(_ body: (Downloads) throws -> Void) throws {
        try withOfflineEngine { try body(Downloads(engine: $0)) }
    }
}

private final class Downloads {
    final class Row {
        var status: EngineMediaResourceStatus?
        let fetch: Disposable
        let observation = MetaDisposable()

        init(fetch: Disposable) { self.fetch = fetch }

        deinit {
            fetch.dispose()
            observation.dispose()
        }
    }

    private typealias Request = (file: Int64, subscriber: Subscriber<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError>)

    private let peerId: EnginePeer.Id
    private let requests = Atomic<[Request]>(value: [])
    private let manager: FetchManagerImpl, engine: TelegramEngine
    private let summary = MetaDisposable()
    private(set) var queued: [Int32] = []

    var requested: [Int64] { requests.with { $0.map(\.file) } }

    init(engine: TelegramEngine, peerId: EnginePeer.Id = OfflineAccount.ownId) {
        (manager, self.engine, self.peerId) = (FetchManagerImpl(engine: engine, storeManager: nil), engine, peerId)
        engine.account.postbox.mediaBox.fetchResource = { [requests] resource, _, _ in
            Signal { subscriber in
                _ = requests.modify { $0 + [((resource as! LocalFileMediaResource).fileId, subscriber)] }
                return EmptyDisposable
            }
        }
        summary.set(manager.entriesSummary.start(next: { [weak self] entries in
            self?.queued = entries.compactMap { if case let .messageId(id) = $0.id.locationKey { return id.id }; return nil }
        }))
    }

    deinit { summary.dispose() }

    private func id(_ message: Int32) -> EngineMessage.Id { EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: message) }

    func start(file: Int64, message: Int32, userInitiated: Bool = true, ranges: IndexSet = IndexSet(integersIn: 0 ..< Int(Int32.max))) -> Row {
        let media = makeTestFile(id: file)
        let user = TelegramUser(id: peerId, accessHash: .personal(1), firstName: "Test", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let reference = AnyMediaReference.message(message: MessageReference(peer: user, author: nil, id: id(message), timestamp: 1, incoming: true, secret: false, threadId: nil), media: media)
        let row = Row(fetch: manager.interactivelyFetched(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), mediaReference: reference, resourceReference: reference.resourceReference(media.resource), ranges: ranges, statsCategory: .file, elevatedPriority: false, userInitiated: userInitiated).start())
        row.observation.set(manager.fetchStatus(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), resource: EngineMediaResource(media.resource)).start(next: { [weak row] in row?.status = $0 }))
        return row
    }

    func cancel(file: Int64, message: Int32) {
        manager.cancelInteractiveFetches(category: .file, location: .chat(peerId), locationKey: .messageId(id(message)), resource: EngineMediaResource(makeTestFile(id: file).resource))
    }

    func cancel(file: Int64) {
        manager.cancelInteractiveFetches(resourceId: makeTestFile(id: file).resource.id.stringRepresentation)
    }

    func remove(file: Int64) { _ = engine.resources.removeCachedResources(ids: [EngineMediaResource.Id(makeTestFile(id: file).resource.id)], force: true, notify: true).start() }

    func pause(file: Int64, _ isPaused: Bool) {
        manager.toggleInteractiveFetchPaused(resourceId: makeTestFile(id: file).resource.id.stringRepresentation, isPaused: isPaused)
    }

    private func subscriber(_ index: Int) -> Subscriber<EngineMediaResourceDataFetchResult, EngineMediaResourceDataFetchError>? {
        requests.with { $0.indices.contains(index) ? $0[index].subscriber : nil }
    }

    func fail(_ index: Int) { subscriber(index)?.putError(.generic) }

    func finish(_ index: Int) {
        let subscriber = subscriber(index)
        subscriber?.putNext(.dataPart(resourceOffset: 0, data: Data(repeating: 1, count: 1024), range: 0 ..< 1024, complete: true))
        subscriber?.putCompletion()
    }
}
