import AccountTestSupport
import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoryCreation

func storyTestGradient(top: PlatformColor, bottom: PlatformColor, size: CGSize) throws -> PlatformImage {
    let gradient = Platform.current.pictures.linearGradient((top, bottom), from: CGPoint(x: 0, y: size.height), to: CGPoint(x: size.width, y: 0))
    return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(gradient, in: CGRect(origin: .zero, size: size)))
}

final class StoryMediaEditingTests: XCTestCase {
    func testMediaRangeIntersection() {
        let a = PlatformMediaRange(start: 2, duration: 8)
        let b = PlatformMediaRange(start: 5, end: 12)
        let overlap = a.intersection(b)
        XCTAssertEqual(overlap.start, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.duration, 5, accuracy: 1e-9)
        XCTAssertEqual(overlap.end, 10, accuracy: 1e-9)

        let disjoint = PlatformMediaRange(start: 20, duration: 4)
        XCTAssertEqual(a.intersection(disjoint).duration, 0, accuracy: 1e-9)
    }

    func testAFilmToPostIsCopiedAndTheDraftKeepsItsFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), draft = StoryDraftFile.temporary("mp4"), film = Data([1, 2, 3])
        defer { OfflineAccount.removeAccountDirectory(root) }
        EngineTempBox.initializeShared(basePath: root.path, processType: "tests", launchSpecificId: 1)
        try film.write(to: draft.url)
        let resources = TelegramEngine(account: try OfflineAccount.open(at: root.path).account).resources, size = CGSize(width: 90, height: 160)
        let cover = try storyTestGradient(top: .white, bottom: .black, size: size)
        let media = try XCTUnwrap(StoryCreationRendering.exportedVideo(draft, cover: cover, coverTime: nil, size: size, duration: 3, areas: []))
        func prepared() -> EngineStoryInputMedia? {
            let answer = expectation(description: "prepared")
            var input: EngineStoryInputMedia?
            let disposable = (media.prepareUpload(resources: resources) |> deliverOnMainQueue).start(next: { input = $0; answer.fulfill() })
            defer { disposable.dispose() }
            wait(for: [answer], timeout: 10)
            return input
        }
        guard case let .video(_, 3, resource, _, _, nil)? = prepared() else { return XCTFail("no film") }
        let copy = try XCTUnwrap(resources.completedResourcePath(id: EngineMediaResource.Id(resource.id)))
        XCTAssertEqual([try Data(contentsOf: URL(fileURLWithPath: copy)), try Data(contentsOf: draft.url)], [film, film])
        try FileManager.default.removeItem(at: draft.url)
        XCTAssertNil(prepared())
    }

    func testPhotoAndBlurredPreviewRenderingWithPlatformImage() throws {
        let size = CGSize(width: 270, height: 480)
        let source = try storyTestGradient(
            top: PlatformColor(red: 0.9, green: 0.95, blue: 1, alpha: 1),
            bottom: PlatformColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1),
            size: size
        )
        var adjustments = StoryCreationDrafts.Adjustments()
        adjustments.enhance = 0.2
        adjustments.link = StoryCreationLink(url: "https://telegram.org", title: "Telegram")
        let rendered = try XCTUnwrap(StoryCreationRendering.photo(source, adjustments: adjustments))
        XCTAssertEqual(rendered.width, 270)
        XCTAssertEqual(rendered.height, 480)

        let blurred = try XCTUnwrap(StoryCreationRendering.blurredPreview(source))
        XCTAssertGreaterThan(blurred.width, 0)
        XCTAssertGreaterThan(blurred.height, 0)
    }
}
