import Foundation
@testable import LoomCompiler
@testable import LoomCore
import LoomNavigation
@testable import LoomDesktop
@testable import LoomTools
import LoomTelegram
@testable import LoomUI
import XCTest

typealias TestHostView = LoomHostView

let hasScreen = ProcessInfo.processInfo.environment["NO_SCREEN"] == nil

final class HostEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    weak var eventWindow: LoomHostWindow?
    var eventPhase: LoomEventPhase = []
    var eventMomentum: LoomEventPhase = []
    var eventModifiers: LoomModifierFlags
    var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
    var timestamp: TimeInterval = 0
    var locationInWindow: CGPoint
    var eventNumber = 0
    var clickCount = 1
    var deltaX: CGFloat = 0
    var deltaY: CGFloat = 0
    var scrollingDeltaX: CGFloat = 0
    var scrollingDeltaY: CGFloat = 0
    var hasPreciseScrollingDeltas = true
    var isDirectionInvertedFromDevice = false
    var magnification: CGFloat = 0
    var rotation: Float = 0
    var keyCode: UInt16
    var isARepeat = false
    var characters: String?
    var charactersIgnoringModifiers: String?

    init(_ kind: LoomEventKind, in window: LoomViewWindow, at point: CGPoint = .zero, key: UInt16 = 0, characters: String? = nil, modifiers: LoomModifierFlags = []) {
        eventKind = kind
        eventWindow = window
        locationInWindow = point
        keyCode = key
        eventModifiers = modifiers
        self.characters = characters
        charactersIgnoringModifiers = characters
    }
}

typealias NSView = LoomHostView


final class NSWindow: LoomViewWindow {
    enum Style { case borderless, titled, closable, resizable }
    enum Backing { case buffered }
    struct Weak { weak var value: LoomViewWindow? }
    static var byNumber: [Int: Weak] = [:]
    static weak var current: LoomViewWindow?
    var stage: DesktopStage?
    var isReleasedWhenClosed = false
    init(contentRect: CGRect, styleMask: [Style], backing: Backing, defer: Bool) {
        super.init(size: contentRect.size)
        NSWindow.byNumber[windowNumber] = Weak(value: self)
    }
    func mount(_ view: LoomHostView?) {
        guard let view else { return root.subviews.forEach { $0.removeFromSuperview() } }
        root.addSubview(view)
        guard hasScreen else { return }
        stage = try? DesktopStage(self, title: "Test")
        XCTAssertNotNil(stage)
        stage?.show()
        drawTestFrame()
    }
    func close() { isVisible = false; stage = nil; (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil) }
}

enum OffscreenWindow { case hidden, orderedFront }

func mountTestView(_ view: LoomView, windows: inout [NSWindow], sRGB: Bool = false, offscreen: OffscreenWindow? = nil) -> LoomView {
    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.mount(view)
    windows.append(window)
    view.updateNow()
    return view
}

class WindowTestCase: XCTestCase {
    var windows: [NSWindow] = []
    func closeTestWindows(detach: Bool = false) {
        for window in windows { if detach { window.mount(nil) }; window.close() }
        windows = []
    }
    private var timer: Timer?
    override func setUp() {
        super.setUp()
        guard hasScreen else { return }
        DesktopStage.install()
        Desktop.drawsFrames = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.008, repeats: true) { _ in drawTestFrame() }
    }
    override func tearDown() {
        timer?.invalidate()
        closeTestWindows()
        super.tearDown()
    }
    func mountWindow(_ view: LoomView, titled: Bool = false) {
        let window = NSWindow(contentRect: view.frame, styleMask: [], backing: .buffered, defer: false)
        window.mount(view)
        windows.append(window)
    }
    func closeLastTestWindow() { windows.removeLast().close() }
}

extension XCTestCase {
    func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }
}

func makeButtonTestView(_ source: String, windows: inout [NSWindow], size: CGSize = CGSize(width: 240, height: 120),
                        theme: LoomTheme = .light, prelude: String? = LoomPrelude.telegram) throws -> LoomView {
    let document = try LoomCompiler.compile(source, prelude: prelude)
    let view = LoomView(document: try Document(data: document.encoded()), theme: theme, frame: CGRect(origin: .zero, size: size))
    return mountTestView(view, windows: &windows)
}

func makeTestPlatformView(wantsLayer: Bool = false) -> NSView { LoomHostView() }

func drawTestFrame() {
    guard let size = Desktop.stage?.window.root.frame.size else { return }
    LoomDesktop.frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
}

func runTestFrames(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.008)); drawTestFrame() }
}

func pointer(_ kind: LoomEventKind, _ p: CGPoint, clicks: Int = 1) {
    switch kind {
    case .primaryDown: LoomDesktop.mouse(1, Float(p.x), Float(p.y), 0, UInt32(clicks), 0)
    case .primaryDragged: LoomDesktop.mouse(0, Float(p.x), Float(p.y), 1, 1, 0)
    case .primaryUp: LoomDesktop.mouse(2, Float(p.x), Float(p.y), 0, UInt32(clicks), 0)
    default: LoomDesktop.mouse(0, Float(p.x), Float(p.y), 0, 1, 0)
    }
    drawTestFrame()
}

extension LoomView {
    func mouseDown(with e: HostEvent) { pointer(.primaryDown, e.locationInWindow, clicks: e.clickCount) }
    func mouseDragged(with e: HostEvent) { pointer(.primaryDragged, e.locationInWindow) }
    func mouseUp(with e: HostEvent) { pointer(.primaryUp, e.locationInWindow, clicks: e.clickCount) }
    func mouseMoved(with e: HostEvent) { pointer(.moved, e.locationInWindow) }
    func mouseExited(with e: HostEvent) { pointer(.moved, e.locationInWindow) }
}

func mouse(_ type: LoomEventKind, location: CGPoint, windowNumber: Int, clicks: Int = 1, pressure: Float = 1) -> HostEvent? {
    let e = HostEvent(type, in: Desktop.stage!.window, at: location)
    e.clickCount = clicks
    return e
}

func mouse(_ type: LoomEventKind, at element: Element, in view: LoomView, dx: CGFloat = 0, clicks: Int = 1) -> HostEvent {
    let rect = view.rect(of: element)
    return mouse(type, location: view.convert(CGPoint(x: rect.midX + dx, y: rect.midY), to: nil), windowNumber: 0, clicks: clicks)!
}

func sendMouse(_ type: LoomEventKind, _ view: LoomView, _ element: Element, x: CGFloat, clicks: Int = 1) {
    let rect = view.rect(of: element)
    sendMouse(type, CGPoint(x: rect.minX + x, y: rect.midY), in: view, clicks: clicks)
}

func sendMouse(_ type: LoomEventKind, _ point: CGPoint, in view: LoomView, clicks: Int = 1) { pointer(type, view.convert(point, to: nil), clicks: clicks) }

func sendScrollWheel(_ view: LoomView, dx: Int32, dy: Int32 = 0, phase: Int64) {
    let p = view.convert(CGPoint(x: 50, y: 30), to: nil)
    if phase == 4 { _ = Desktop.stage?.endScroll(.ended); return runTestFrames(0.4) }
    LoomDesktop.scroll(Float(p.x), Float(p.y), Float(dx), Float(dy), true)
    drawTestFrame()
}

func sendClick(_ view: LoomView, _ p: CGPoint) {
    sendMouse(.primaryDown, p, in: view)
    sendMouse(.primaryUp, p, in: view)
}

typealias NSEvent = HostEvent

extension HostEvent {
    typealias EventType = LoomEventKind
    typealias ModifierFlags = LoomModifierFlags
    static var numbered: [Int: LoomViewWindow] = [:]
    static func mouseEvent(with type: EventType, location: CGPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: Any?, eventNumber: Int, clickCount: Int, pressure: Float) -> HostEvent? {
        let e = HostEvent(type, in: NSWindow.current ?? Desktop.stage!.window, at: location, modifiers: modifierFlags)
        e.eventNumber = eventNumber; e.clickCount = clickCount
        return e
    }
    static func keyEvent(with type: EventType, location: CGPoint, modifierFlags: ModifierFlags, timestamp: TimeInterval, windowNumber: Int, context: Any?, characters: String, charactersIgnoringModifiers: String, isARepeat: Bool, keyCode: UInt16) -> HostEvent? {
        HostEvent(type, in: NSWindow.current ?? Desktop.stage!.window, at: location, key: keyCode, characters: characters, modifiers: modifierFlags)
    }
}

extension LoomEventKind {
    static let leftMouseDown = LoomEventKind.primaryDown, leftMouseUp = LoomEventKind.primaryUp, rightMouseDown = LoomEventKind.secondaryDown, rightMouseUp = LoomEventKind.secondaryUp, mouseMoved = LoomEventKind.moved, leftMouseDragged = LoomEventKind.primaryDragged
}

#if !os(macOS)
typealias CFTimeInterval = Double
#endif

protocol TestControl: LoomNativeControl { var view: NSView { get } }
extension TestControl { var mountHost: LoomHost { view } }
extension NSWindow { typealias StyleMask = [Style] }

enum RichInputRowTests {
    static func context(_ made: (Any) -> Void) -> LoomUIContext { LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField]) }
}

extension LoomCompilation {
    static func useInProcessCompiler() { useCompiler { _ in nil } }
}

#if !canImport(ObjectiveC)
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
typealias TestWindow = LoomViewWindow
