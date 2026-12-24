import XCTest
@testable import GalleryUI

final class GalleryCaptionScrollTests: XCTestCase {
    func testStaleCaptionFadeCompletionDoesNotRemoveCaptionAfterTransition() {
        XCTAssertTrue(shouldRemoveGalleryCaptionAfterFade(completed: true, fadeGeneration: 2, currentGeneration: 2))
        XCTAssertFalse(shouldRemoveGalleryCaptionAfterFade(completed: true, fadeGeneration: 2, currentGeneration: 3))
        XCTAssertFalse(shouldRemoveGalleryCaptionAfterFade(completed: false, fadeGeneration: 2, currentGeneration: 2))
    }
}
