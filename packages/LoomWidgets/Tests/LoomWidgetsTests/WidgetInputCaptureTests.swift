import XCTest
import LoomCompiler
import LoomCore
import PlatformInputFixtures
import PlatformMac
@_spi(LoomTools) import LoomUI
@testable import LoomWidgets

extension LoomView: @retroactive MacWidgetSurface {}

final class WidgetInputCaptureTests: XCTestCase {
    private var locks = 0, unlocks = 0

    override func setUp() {
        super.setUp()
        let capture = LoomView.pointerCapture, active = LoomView.appIsActive
        addTeardownBlock {
            LoomView.releaseActivePointerLock()
            LoomView.pointerCapture = capture
            LoomView.appIsActive = active
            XCTAssertEqual(self.locks, self.unlocks)
        }
        LoomView.pointerCapture = LoomPointerCapture(lock: { [weak self] in self?.locks += 1 }, unlock: { [weak self] in self?.unlocks += 1 })
        LoomView.appIsActive = { true }
    }

    private func makeHost(_ source: String, theme: LoomTheme = .light) throws -> (LoomWidgetHostView, LoomView, PlatformInputStage, LoomView) {
        let stage = PlatformInputStage(size: CGSize(width: 360, height: 220))
        let draft = LoomView(document: try LoomCompiler.compile("Rect()"), theme: theme)
        draft.frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        stage.add(draft)
        let host = LoomWidgetHostView()
        let document = try LoomCompiler.compile(source, trust: .untrusted)
        let session = LoomWidgetSession(document: document, state: [:], theme: theme, locale: "en", canRequest: false, ask: { _ in }, request: { _, _ in })
        let view = session.makeView(width: 360)
        view.frame = CGRect(x: 0, y: 44, width: 360, height: 160)
        stage.add(view)
        host.captureHint = "Press Esc to exit"
        host.display(view)
        host.setPlayable(true)
        XCTAssertTrue(LoomWidgetHostView.router(for: view) === host)
        host.returnToInput = { stage.focus(draft) }
        XCTAssertTrue(stage.focus(draft))
        view.updateNow()
        addTeardownBlock { withExtendedLifetime(stage) {} }
        return (host, view, stage, draft)
    }

    private func input(_ kind: PlatformEventKind, _ stage: PlatformInputStage, over view: LoomView? = nil, at p: CGPoint = .zero, magnification: Double = 0,
                       _ change: (DesktopInputEvent) -> DesktopInputEvent = { $0 }) throws -> PlatformInputEvent {
        let event = DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, clickCount: 1, hasPreciseScrollingDeltas: true,
                                      location: view?.point(p, toHost: nil) ?? p)
        return try XCTUnwrap(stage.event(change(event), magnification: magnification))
    }

    private func click(_ view: LoomView, _ stage: PlatformInputStage, _ p: CGPoint = CGPoint(x: 180, y: 80)) throws {
        for kind in [PlatformEventKind.mouseDown, .mouseUp] { view.deliver(try input(kind, stage, over: view, at: p)) }
    }

    private func key(_ code: UInt16, _ text: String, _ stage: PlatformInputStage, modifiers: DesktopKeyModifiers = []) throws -> PlatformInputEvent {
        try input(.keyDown, stage) { $0.copy(characters: text, keyPress: code, modifiers: modifiers) }
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat, _ stage: PlatformInputStage) throws -> PlatformInputEvent {
        try input(.mouseMoved, stage) { $0.copy(deltaX: dx, deltaY: dy) }
    }

    private func scroll(_ dy: CGFloat, _ phase: PlatformScrollPhase, momentum: PlatformScrollPhase = .none, _ stage: PlatformInputStage, over view: LoomView, at p: CGPoint) throws -> PlatformInputEvent {
        let event = try input(.scroll, stage, over: view, at: p) { $0.copy(scrollingDeltaY: dy, scrollPhase: phase, momentumScrollPhase: momentum) }
        XCTAssertEqual([event.scrollPhase, event.momentumScrollPhase], [phase, momentum])
        return event
    }

    private func magnify(_ amount: Double, _ phase: PlatformScrollPhase, _ stage: PlatformInputStage, over view: LoomView, at p: CGPoint) throws -> PlatformInputEvent {
        let event = try input(.magnify, stage, over: view, at: p, magnification: amount) { $0.copy(scrollPhase: phase) }
        XCTAssertEqual([event.kind == .magnify, event.scrollPhase == phase], [true, true])
        return event
    }

    private let game = """
    state yaw = 0.0
    state wheel = 0.0
    state keys = ""
    state playing = false
    state held = false
    on key(code) { keys = keys + code + ","; held = true }
    on keyUp(code) { held = false }
    Rect().frame(width: 360, height: 160).fill(.text)
        .onLook { yaw = yaw + dx; playing = locked }
        .onScroll { wheel = wheel + dy }
    """

    func testAClickCapturesTheMouseAndOneEscapeReleasesEverything() throws {
        let (host, view, stage, draft) = try makeHost(game)
        try click(view, stage)
        XCTAssertTrue(stage.window.hasFocus(in: view))
        XCTAssertTrue(view.pointerLocked)
        XCTAssertTrue(view.inputCaptureHintShown)
        XCTAssertEqual(view.runtime.value(of: "playing"), .bool(true))

        XCTAssertTrue(host.route(try move(5, 2, stage)))
        XCTAssertTrue(host.route(try move(1, 0, stage)))
        view.flushPointerLook()
        XCTAssertEqual(try XCTUnwrap(view.runtime.value(of: "yaw")?.asDouble), 6, accuracy: 0.001)

        XCTAssertTrue(host.route(try scroll(-3, .began, stage, over: view, at: CGPoint(x: 180, y: 80))))
        XCTAssertNotEqual(try XCTUnwrap(view.runtime.value(of: "wheel")?.asDouble), 0)

        XCTAssertFalse(host.route(try key(0, "a", stage, modifiers: .command)))
        XCTAssertTrue(view.pointerLocked)

        XCTAssertTrue(host.route(try key(53, "\u{1b}", stage)))
        XCTAssertFalse(view.pointerLocked)
        XCTAssertTrue(stage.window.hasFocus(in: draft))
        XCTAssertFalse(view.inputCaptureHintShown)
        XCTAssertEqual(view.runtime.value(of: "keys"), .string("escape,"))
        XCTAssertEqual(view.runtime.value(of: "playing"), .bool(false))
        XCTAssertFalse(host.route(try move(5, 0, stage)))
        XCTAssertEqual(locks, 1)
        XCTAssertEqual(unlocks, 1)
    }

    func testViewportControlsWidgetPlaybackAndFocusInBothThemes() throws {
        for theme in [LoomTheme.light, .dark] {
            let (host, view, stage, _) = try makeHost(game, theme: theme)
            XCTAssertTrue(view.playbackActive)
            let image = PlatformImage(try XCTUnwrap(view.snapshotImage(scale: 1)))
            let pixels = try XCTUnwrap(image.pixels(width: image.width, height: image.height, colorSpace: .sRGB))
            let start = (80 * image.width + 180) * 4
            for (channel, expected) in zip(pixels.premultipliedRGBA[start ..< start + 4], theme.isDark ? [255, 255, 255, 255] : [0, 0, 0, 255]) {
                XCTAssertEqual(Double(channel), expected, accuracy: 1)
            }
            try click(view, stage)
            XCTAssertTrue(view.pointerLocked)
            XCTAssertTrue(view.inputCaptureHintShown)
            XCTAssertTrue(host.route(try key(0, "a", stage)))
            XCTAssertEqual(view.runtime.value(of: "held"), .bool(true))
            host.setInViewport(false)
            XCTAssertEqual(view.runtime.value(of: "held"), .bool(false))
            XCTAssertFalse(view.playbackActive)
            XCTAssertFalse(view.pointerLocked)
            XCTAssertFalse(stage.window.hasFocus(in: view))
            host.setInViewport(true)
            XCTAssertTrue(view.playbackActive)
            try click(view, stage)
            XCTAssertTrue(view.pointerLocked)
            XCTAssertFalse(host.route(try input(.rightMouseDown, stage, over: view, at: CGPoint(x: 180, y: 80))))
            XCTAssertFalse(view.pointerLocked)
            XCTAssertTrue(stage.window.hasFocus(in: view))
        }
    }

    private func gestureHost() throws -> (LoomWidgetHostView, LoomView, PlatformInputStage) {
        let (host, view, stage, _) = try makeHost("""
        state wheel = 0.0
        state pinches = 0
        state presses = 0
        VStack(spacing: 0) {
            Rect().frame(width: 360, height: 80).onScroll { wheel = wheel + dy }.onMagnify { pinches += 1 }
            Rect().frame(width: 360, height: 80).onTap { presses += 1 }
        }
        """)
        try click(view, stage, beside)
        XCTAssertTrue(stage.window.hasFocus(in: view))
        XCTAssertFalse(view.pointerLocked)
        return (host, view, stage)
    }

    private let over = CGPoint(x: 180, y: 40)
    private let beside = CGPoint(x: 180, y: 120)

    func testGesturesOverAFocusedWidgetGoToItsHandlersAndOthersReachTheChat() throws {
        let (host, view, stage) = try gestureHost()
        XCTAssertTrue(host.route(try scroll(-2, .began, stage, over: view, at: over)))
        XCTAssertTrue(host.route(try scroll(-2, .active, stage, over: view, at: beside)))
        XCTAssertTrue(host.route(try scroll(0, .ended, stage, over: view, at: beside)))
        XCTAssertTrue(host.route(try scroll(-1, .none, momentum: .active, stage, over: view, at: beside)))
        XCTAssertEqual(try XCTUnwrap(view.runtime.value(of: "wheel")?.asDouble), -5, accuracy: 0.001)
        XCTAssertFalse(host.route(try scroll(-2, .began, stage, over: view, at: beside)))
        XCTAssertFalse(host.route(try scroll(-2, .active, stage, over: view, at: over)))
        XCTAssertEqual(try XCTUnwrap(view.runtime.value(of: "wheel")?.asDouble), -5, accuracy: 0.001)
    }

    func testAPinchStaysWithTheWidgetItBeganOver() throws {
        let (host, view, stage) = try gestureHost()
        XCTAssertTrue(host.route(try magnify(0.1, .began, stage, over: view, at: over)))
        XCTAssertTrue(host.route(try magnify(0.1, .active, stage, over: view, at: beside)))
        XCTAssertTrue(host.route(try magnify(0, .ended, stage, over: view, at: beside)))
        XCTAssertFalse(host.route(try magnify(0.1, .began, stage, over: view, at: beside)))
        XCTAssertFalse(host.route(try magnify(0.1, .active, stage, over: view, at: over)))
        XCTAssertGreaterThan(try XCTUnwrap(view.runtime.value(of: "pinches")?.asDouble), 0)
    }
}
