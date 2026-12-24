import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomCompiler

final class ButtonStateTests: WindowTestCase {
    func testNewPropertiesSurviveTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Button { Text(\"A\") }.hoverColor(.track).pressOpacity(1).onLongPress { emit(\"long\") }")
        let decoded = try Document(data: doc.encoded())
        for key in [PropKey.hoverColor, .pressOpacity, .onLongPress] {
            XCTAssertTrue(decoded.nodes.contains { $0.props.contains { $0.key == key } }, "\(key)")
        }
    }
}
