import Foundation
@testable import TelegramMediaImages
import XCTest

final class TextAttachmentFileTests: XCTestCase {
    func testKeepsTheBytesAndBothNames() {
        let files = [textAttachmentFile(data: Data([1]), filename: "first.png"), textAttachmentFile(data: Data([2]), filename: "second.png")]
        XCTAssertTrue(files.allSatisfy(\.isRegularFile))
        XCTAssertEqual(files.map(\.filename), ["first.png", "second.png"])
        XCTAssertEqual(files.map(\.preferredFilename), ["first.png", "second.png"])
        XCTAssertEqual(files.map(\.regularFileContents), [Data([1]), Data([2])])
    }
}
