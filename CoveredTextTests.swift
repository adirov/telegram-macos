import CLoomHost
import CoreGraphics
import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop
@testable import LoomUI

final class CoveredTextTests: XCTestCase {
    func testATextUnderATapAreaKeepsItsLinkAndItsSpoiler() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        let captured = loom_host_capture(image.path, 96, 96, 1, { _, _, _, _ in },
                                         { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false })
        guard captured else { return XCTFail("Could not initialize the desktop text system") }
        let size = CGSize(width: 200, height: 60), point = CGPoint(x: 100, y: 30)
        for (span, expected) in [("Span(\"MMMM\").link(\"page\")", "link page"), ("Span(\"MMMM\").spoiler()", "text reveal"), ("Span(\"MMMM\")", "card")] {
            let document = try LoomCompiler.compile("""
            ZStack(alignment: .topLeading) {
                VStack { Text { \(span) }.font(size: 40).frame(width: 200, height: 60).textAlign(.center) }
                    .onLink { emit("link", url) }.onTextAction { emit("text", phase) }
                Rect().background("clear").frame(width: 200, height: 60).onTap { emit("card") }
            }
            """)
            let screen = try Screen(document: document, title: "", size: size, state: [:])
            var events: [String] = []
            screen.emitted = { name, args in
                events.append(([name] + args.map(\.text)).joined(separator: " "))
                return true
            }
            screen.frame(size, scale: 1, time: 0)
            screen.down(point, button: 0, clicks: 1, modifiers: 0)
            screen.up(point, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(events, [expected], span)
        }
    }
}
