import TelegramMediaResources
import XCTest

final class AlbumArtResourceTests: XCTestCase {
    func testTheCacheKeyDiffersOnlyOnWindows() {
        let resource = ExternalMusicAlbumArtResource(title: "Who Are You?", performer: "AC/DC", isThumbnail: true)
        #if os(Windows)
        XCTAssertEqual(resource.id.stringRepresentation, "ext-album-art-thump-Who Are You_-AC_DC")
        #else
        XCTAssertEqual(resource.id.stringRepresentation, "ext-album-art-thump-Who Are You?-AC_DC")
        #endif
    }
}
