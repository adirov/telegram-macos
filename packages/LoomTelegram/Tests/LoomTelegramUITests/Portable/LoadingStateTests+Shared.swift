import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LoadingStateTests: WindowTestCase {
    func makeView(_ source: String, size: CGSize = CGSize(width: 400, height: 600)) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(origin: .zero, size: size))
        view.updateNow()
        return view
    }

    func elements(_ view: LoomView, _ kind: NodeKind) -> [Element] {
        var r: [Element] = []
        view.runtime.root.forEachDescendant { if $0.kind == kind { r.append($0) } }
        return r
    }

    func testEmptyStateFillsTheRestOfTheViewportAndKeepsRowsAbove() throws {
        let view = try makeView("""
        state empty = true
        FillScreen {
            SectionGap()
            Card { Row(id: "search") { RowTitle(text: "Search") } }
            if empty { EmptyState(text: "Nothing found", header: "No results") } else { Card { for i in range(40) { Row(id: i) { RowTitle(text: "Row \\(i)") } } } }
        }
        """)
        let scroll = try XCTUnwrap(view.firstScroll())
        let fill = try XCTUnwrap(scroll.layoutChildren.first { $0.style.maxHeight == .infinity })
        let search = try XCTUnwrap(elements(view, .text).first { $0.style.text == "Search" })
        XCTAssertEqual(fill.frame.minY, 20 + 41)
        XCTAssertEqual(fill.frame.maxY, 600)
        XCTAssertEqual(scroll.contentSize.height, 620)
        let texts = elements(view, .text)
        let body = try XCTUnwrap(texts.first { $0.style.text == "Nothing found" })
        let header = try XCTUnwrap(texts.first { $0.style.text == "No results" })
        XCTAssertTrue(body.layoutParent === fill)
        XCTAssertEqual(body.frame.minY, ((fill.frame.height - body.frame.height) / 2).rounded(.down))
        XCTAssertEqual((header.layoutParent?.frame.minY ?? 0) + header.frame.maxY, body.frame.minY)

        view.runtime.set("empty", .bool(false))
        view.updateNow()
        XCTAssertTrue(elements(view, .text).first { $0.style.text == "Search" } === search)
        XCTAssertGreaterThan(scroll.contentSize.height, 1000)
        XCTAssertNil(scroll.layoutChildren.first { $0.style.maxHeight == .infinity })
    }

    func testSpinningViewsAreFreed() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let view = try makeView("""
            state loading = true
            FillScreen { SectionGap(); Card { Row(id: "a") { RowTitle(text: "A"); Spacer(); RowLoading() } }; if loading { LoadingState() } }
            """)
            _ = mountTestView(view, windows: &windows)
            XCTAssertEqual(elements(view, .spinner).count, 2)
            weakView = view
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertNil(weakView, "LoomView with spinners leaked")
    }

    func testScrollChildrenWithoutFillKeepTheirHeight() throws {
        let view = try makeView("ScrollView { VStack { Text(\"a\") }; VStack { Text(\"b\") }.fillHeight(); VStack { Text(\"c\") } }", size: CGSize(width: 200, height: 300))
        let scroll = try XCTUnwrap(view.firstScroll())
        let children = scroll.layoutChildren
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual(children[1].frame.minY, children[0].frame.maxY)
        XCTAssertEqual(children[1].frame.height, 300 - children[0].frame.height - children[2].frame.height + children[2].frame.height)
        XCTAssertEqual(children[2].frame.minY, 300)
        XCTAssertEqual(scroll.contentSize.height, 300 + children[2].frame.height)
    }
}
