import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
@testable import LoomUI
import XCTest

final class LiveRegistryTests: XCTestCase {
    let id = "main.split"
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-live-\(UUID())")

    var source: URL { root.appendingPathComponent("packages/ChatListUI/Sources/ChatListUI/Loom/main.split.loom") }
    var bundled: URL { root.appendingPathComponent("bundled.loom") }
    var oldCompiler: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(layout("leading"))
        try Data(layout("leading").utf8).write(to: bundled)
        oldCompiler = LoomCompilation.compile
        LoomCompilation.compile = { text, prelude, libraries, trust in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(trust, .app)
            return try LoomCompiler.compileWithSourceMap(text, prelude: prelude, libraries: libraries, trust: trust)
        }
    }

    override func tearDownWithError() throws {
        LoomCompilation.compile = oldCompiler
        try FileManager.default.removeItem(at: root)
    }

    func layout(_ side: String) -> String {
        "meta layout = \"\(side)\"\nText(\"Split\")"
    }

    func write(_ text: String, atomic: Bool = true) throws {
        try Data(text.utf8).write(to: source, options: atomic ? .atomic : [])
    }

    func testCheckoutPreludeMatchesBundledPrelude() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resources = package.appendingPathComponent("Sources/LoomTelegram/Resources")
        let source = try String(contentsOf: resources.appendingPathComponent("prelude.loom"), encoding: .utf8)
        XCTAssertTrue(LoomPrelude.expand(LoomPrelude.assemble(source, families: resources.appendingPathComponent("families"))) == LoomPrelude.telegram)
    }
}
