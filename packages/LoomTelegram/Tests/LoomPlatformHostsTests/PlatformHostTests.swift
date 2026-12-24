#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import XCTest
@testable import LoomPlatformHosts

final class PlatformHostTests: XCTestCase {
    private final class Recorder: LoomHostView {
        var taken: [LoomInputEvent] = []
        override func rightMouseDown(with event: LoomInputEvent) { taken.append(event) }
    }

    private final class Pointer: PlatformInputEvent {
        let kind: PlatformEventKind
        let hostWindow: PlatformWindow?
        var modifiers: PlatformModifierFlags = []
        var keyPress: UInt16?
        var characters: String?
        var scrollPhase = PlatformScrollPhase.none
        var momentumScrollPhase = PlatformScrollPhase.none
        var scrollingDeltaY: CGFloat = 0
        var locationInWindow = CGPoint.zero
        var clickCount = 1
        var stage = 0

        init(_ kind: PlatformEventKind, in window: PlatformWindow? = nil) { (self.kind, hostWindow) = (kind, window) }

        var timestamp: TimeInterval { 7 }
        var isARepeat: Bool { false }
        var charactersIgnoringModifiers: String? { characters }
        var scrollingDeltaX: CGFloat { 3 }
        var hasPreciseScrollingDeltas: Bool { true }
        var deltaX: CGFloat { 1 }
        var deltaY: CGFloat { 2 }
    }

    private func makeWindow() -> LoomViewWindow {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100))
        window.origin = CGPoint(x: 30, y: 40)
        return window
    }

    private func add(_ frame: CGRect, to parent: LoomHostView) -> LoomHostView {
        let view = LoomHostView(frame: frame)
        parent.addSubview(view)
        return view
    }

    func testViewsAnswerAsHosts() throws {
        let window = makeWindow()
        let outer = add(CGRect(x: 10, y: 20, width: 100, height: 50), to: window.root), inner = add(CGRect(x: 80, y: 5, width: 40, height: 10), to: outer)
        let host: PlatformHost = inner, parent: PlatformHost = outer
        XCTAssertTrue(host.parentHost === outer && host.hostWindow === window)
        XCTAssertTrue(parent.subhosts.first === inner && parent.subhosts.count == 1)
        XCTAssertTrue(host.isWithin(parent) && host.isWithin(host) && !parent.isWithin(host))
        XCTAssertEqual(host.exposedBounds, CGRect(x: 0, y: 0, width: 20, height: 10))
        XCTAssertEqual(host.point(CGPoint(x: 1, y: 2), toHost: parent), CGPoint(x: 81, y: 7))
        XCTAssertEqual(host.rect(CGRect(x: 0, y: 0, width: 4, height: 4), toHost: nil), CGRect(x: 90, y: 25, width: 4, height: 4))
        XCTAssertEqual(host.point(CGPoint(x: 91, y: 27), fromHost: nil), CGPoint(x: 1, y: 2))
        XCTAssertTrue(parent.host(at: CGPoint(x: 92, y: 27)) === inner)
        XCTAssertFalse(host.isConcealed)
        outer.isHidden = true
        XCTAssertTrue(host.isConcealed)
    }

    func testSlotsGoBelowTheirSibling() {
        let parent = LoomHostView(frame: CGRect(x: 0, y: 0, width: 50, height: 50)), top = add(.zero, to: parent)
        let below = LoomHostView(), above = LoomHostView(), host: PlatformHost = parent
        host.attachSlot(below, below: top)
        host.attachSlot(above, below: nil)
        XCTAssertEqual(parent.subviews.map(ObjectIdentifier.init), [below, top, above].map(ObjectIdentifier.init))
    }

    func testLayoutObservationReportsOwnAndParentMovesUntilCancelled() {
        let outer = LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 50)), inner = add(CGRect(x: 0, y: 0, width: 10, height: 10), to: outer)
        var changes = 0
        let host: PlatformHost = inner, observation = host.observeLayout { changes += 1 }
        inner.frame.size.width = 20
        XCTAssertEqual(changes, 1)
        inner.frame.origin.x = 5
        XCTAssertEqual(changes, 2)
        outer.frame.origin.y = 9
        XCTAssertEqual(changes, 3)
        observation.cancel()
        inner.frame = .zero
        XCTAssertEqual(changes, 3)
    }

    func testLayoutObservationReportsScrolling() {
        let scroll = ScrollView(frame: CGRect(x: 0, y: 0, width: 50, height: 50)), document = LoomHostView(frame: CGRect(x: 0, y: 0, width: 50, height: 300))
        scroll.documentView = document
        let row = add(CGRect(x: 0, y: 0, width: 50, height: 20), to: document)
        var changes = 0
        let host: PlatformHost = row, observation = host.observeLayout { changes += 1 }
        scroll.offset = CGPoint(x: 0, y: 40)
        XCTAssertEqual(changes, 1)
        observation.cancel()
    }

    func testHostReportsEveryWindowItMovesTo() {
        let first = makeWindow(), second = makeWindow(), view = LoomHostView()
        first.root.addSubview(view)
        var windows: [ObjectIdentifier?] = []
        let host: PlatformHost = view, observation = host.observeHostWindow { windows.append($0.map(ObjectIdentifier.init)) }
        second.root.addSubview(view)
        view.removeFromSuperview()
        XCTAssertTrue(windows.contains(ObjectIdentifier(second)))
        XCTAssertEqual(windows.last, .some(nil))
        let count = windows.count
        observation.cancel()
        first.root.addSubview(view)
        XCTAssertEqual(windows.count, count)
    }

    func testWindowAnswersAsPlatformWindow() {
        let window = makeWindow(), view = add(CGRect(x: 10, y: 10, width: 20, height: 20), to: window.root), other = add(.zero, to: window.root)
        let host: PlatformWindow = window
        XCTAssertTrue(host.contentHost === window.root && host.host(at: CGPoint(x: 15, y: 15)) === view)
        XCTAssertEqual(host.convertToScreen(CGRect(x: 1, y: 2, width: 3, height: 4)), CGRect(x: 31, y: 42, width: 3, height: 4))
        XCTAssertEqual(host.convertFromScreen(CGRect(x: 31, y: 42, width: 3, height: 4)), CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertEqual(host.isFullScreen, window.isFullScreen == true)
        window.isVisible = false
        XCTAssertFalse(host.isExposed)
        host.setTitle("Chats")
        XCTAssertEqual(window.title, "Chats")
        for movable in [false, true] {
            host.isMovable = movable
            XCTAssertEqual(window.isMovable, movable)
        }
        var changes = 0
        let observation = host.observeFocus { changes += 1 }
        window.makeFirstResponder(view)
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(host.hasFocus(in: window.root) && host.hasFocus(in: view) && !host.hasFocus(in: other))
        observation.cancel()
        window.makeFirstResponder(nil)
        XCTAssertEqual(changes, 1)
        XCTAssertFalse(host.hasFocus(in: window.root))
    }

    func testHasSheetHasNoAnswerYet() {
        XCTAssertFalse((makeWindow() as PlatformWindow).hasSheet)
    }

    func testTitlebarButtonFramesHaveNoAnswerYet() {
        XCTAssertTrue((makeWindow() as PlatformWindow).titlebarButtonFrames.isEmpty)
    }

    func testReplaceEditedTextHasNoAnswerYetAndKeepsTheFocus() {
        let window = makeWindow(), field = add(CGRect(x: 0, y: 0, width: 10, height: 10), to: window.root)
        window.makeFirstResponder(field)
        (window as PlatformWindow).replaceEditedText(of: field, with: "Text")
        XCTAssertTrue(window.focusTarget === field)
    }

    func testDeliveryPassesOnlyTheKindsTheMacPasses() {
        let view = Recorder(frame: CGRect(x: 0, y: 0, width: 10, height: 10)), host: PlatformHost = view
        host.deliver(Pointer(.rightMouseDown))
        XCTAssertTrue(view.taken.isEmpty)
    }

    func testLayersAnswerAsSurfaces() throws {
        let view = LoomHostView(frame: CGRect(x: 1, y: 2, width: 30, height: 40)), layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 5, height: 5))
        let surface = try XCTUnwrap((view as PlatformHost).compositingSurface)
        XCTAssertEqual(surface.frame, view.frame)
        try XCTUnwrap(view.layer).addSublayer(layer)
        XCTAssertTrue(surface.childSurfaces.first === layer && (layer as PlatformSurface).parentSurface === surface)
        layer.opacity = 0.5
        layer.backgroundColor = LoomColor(red: 0, green: 0, blue: 0, alpha: 0.25)
        let leaf: PlatformSurface = layer
        XCTAssertEqual(leaf.shownOpacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(leaf.fillAlpha, 0.25, accuracy: 0.001)
        XCTAssertTrue(leaf.isShown && !leaf.hasContents && !leaf.isMoving)
        layer.isHidden = true
        XCTAssertFalse(leaf.isShown)
    }

    func testEventsKeepTheirValuesBothWays() {
        let window = makeWindow(), pointer = Pointer(.scroll, in: window)
        (pointer.scrollPhase, pointer.momentumScrollPhase, pointer.scrollingDeltaY) = (.active, .ended, -8)
        (pointer.modifiers, pointer.locationInWindow, pointer.stage) = ([.shift, .command], CGPoint(x: 4, y: 5), 2)
        let event = pointer.loomEvent
        XCTAssertTrue(event.eventKind == .scroll && event.eventWindow === window)
        XCTAssertTrue(event.eventPhase == .changed && event.eventMomentum == .ended && event.eventModifiers == [.shift, .command])
        XCTAssertEqual([event.scrollingDeltaX, event.scrollingDeltaY, event.deltaX, event.deltaY], [3, -8, 1, 2])
        XCTAssertEqual(event.locationInWindow, CGPoint(x: 4, y: 5))
        let back = event.platformEvent
        XCTAssertTrue(back.kind == .scroll && back.hostWindow === window && back.scrollPhase == .active && back.momentumScrollPhase == .ended)
        XCTAssertEqual(back.stage, 2)
        XCTAssertNil(back.keyPress)
    }

    func testEveryKindSurvivesTheRoundTrip() {
        let kinds: [PlatformEventKind] = [.mouseDown, .mouseDragged, .mouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp, .otherMouseDown, .otherMouseDragged,
                                          .otherMouseUp, .mouseMoved, .mouseEntered, .mouseExited, .pressure, .scroll, .swipe, .magnify, .rotate, .keyDown, .keyUp, .modifiersChanged, .other]
        for kind in kinds { XCTAssertEqual(PlatformEventKind(LoomEventKind(kind)), kind) }
        XCTAssertEqual(PlatformEventKind(LoomEventKind.smartMagnify), .other)
    }

    func testKeysAndCopiesFollowTheMac() throws {
        let window = makeWindow(), key = Pointer(.keyDown), press = Pointer(.mouseDown)
        (key.keyPress, key.characters, press.modifiers, press.clickCount) = (0x24, "\r", [.control, .shift], 0)
        let typed = key.loomEvent.platformEvent
        XCTAssertEqual(typed.keyPress, 0x24)
        XCTAssertTrue(typed.isReturn(withCommand: false))
        XCTAssertNil(typed.moved(to: .zero, in: window))
        let click = press.loomEvent.platformEvent
        XCTAssertEqual(try XCTUnwrap(click.removingModifiers(.control)).modifiers, .shift)
        XCTAssertEqual(click.modifiers, [.control, .shift])
        let moved = try XCTUnwrap(click.moved(to: CGPoint(x: 6, y: 7), in: window))
        XCTAssertTrue(moved.hostWindow === window && moved.kind == .mouseDown)
        XCTAssertEqual(moved.locationInWindow, CGPoint(x: 6, y: 7))
        let replayed = try XCTUnwrap(click.replayed(as: .mouseUp, at: .zero, in: window))
        XCTAssertTrue(replayed.kind == .mouseUp && replayed.clickCount == 1)
        XCTAssertNil(click.replayed(as: .scroll, at: .zero, in: window))
    }
}
#endif
