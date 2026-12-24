import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class RichTextTests: XCTestCase {
    func testMarkdownMatchesLegacyParsing() {
        var md = LoomMarkdown.parse("Tap **here** to [learn more](https://telegram.org) now")
        XCTAssertEqual(md.string, "Tap here to learn more now")
        XCTAssertEqual(md.bold, [NSRange(location: 4, length: 4)])
        XCTAssertEqual(md.links.map { $0.range }, [NSRange(location: 12, length: 10)])
        XCTAssertEqual(md.links.map { $0.target }, ["https://telegram.org"])

        md = LoomMarkdown.parse("**[bold link](x)** and **open")
        XCTAssertEqual(md.string, "bold link and open")
        XCTAssertEqual(md.bold, [NSRange(location: 0, length: 9)])
        XCTAssertEqual(md.links.first?.range, NSRange(location: 0, length: 9))

        md = LoomMarkdown.parse("[a\\]b](c\\)d) [not a link] [x](y")
        XCTAssertEqual(md.string, "a]b [not a link] [x](y")
        XCTAssertEqual(md.links.first?.target, "c)d")
        XCTAssertEqual(md.links.count, 1)

        md = LoomMarkdown.parse("code to t***@g***.com\n\n[Cancel]()", bold: false)
        XCTAssertEqual(md.string, "code to t***@g***.com\n\nCancel")
        XCTAssertTrue(md.bold.isEmpty)
        XCTAssertEqual(md.links.map { $0.target }, [""])
        XCTAssertFalse(LoomMarkdown.needsParsing("a **b**", bold: false))
        md = LoomMarkdown.parse("plain")
        XCTAssertEqual(md.string, "plain")
        XCTAssertTrue(md.bold.isEmpty && md.links.isEmpty)
    }

    let source = """
    Screen {
        Footer(text: "Plain footer")
        Footer(text: "Read **the terms** or [open the link](tg://x) please")
        Text("Same **text**").font(.caption)
    }
    """
}
