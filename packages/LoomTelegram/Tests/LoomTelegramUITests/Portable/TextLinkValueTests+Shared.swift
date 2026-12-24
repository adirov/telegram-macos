import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class TextLinkValueTests: XCTestCase {
    let spans = "VStack { Text(spans: [[\"text\": \"Write to \"], [\"text\": \"the desk\", \"link\": \"link:0\"], [\"text\": \" or visit \"], [\"text\": \"the site\", \"link\": \"link:1\"]]).selectable().onLink { }.padding(16) }"

    func testMergingKeepsTheScreenResolverOverTheBaseOne() {
        let base = LoomLibraries()
        base.linkValue = { _ in "base" }
        let screen = LoomLibraries()
        screen.linkValue = { _ in "screen" }
        XCTAssertEqual(base.merged(with: screen).linkValue?("x") as? String, "screen")
        XCTAssertEqual(base.merged(with: LoomLibraries()).linkValue?("x") as? String, "base")
        XCTAssertNil(LoomLibraries().merged(with: LoomLibraries()).linkValue)
    }
}
