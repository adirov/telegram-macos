#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import PlatformServices

public extension PlatformInputEvent {
    var loomEvent: LoomInputEvent { (self as? LoomInputEvent) ?? HostInputEvent(self) }
}

public extension LoomInputEvent {
    var platformEvent: PlatformInputEvent { (self as? PlatformInputEvent) ?? HostInputEvent(self) }
}

private let eventKinds: [PlatformEventKind: LoomEventKind] = [
    .mouseDown: .primaryDown, .mouseDragged: .primaryDragged, .mouseUp: .primaryUp,
    .rightMouseDown: .secondaryDown, .rightMouseDragged: .secondaryDragged, .rightMouseUp: .secondaryUp,
    .otherMouseDown: .otherDown, .otherMouseDragged: .otherDragged, .otherMouseUp: .otherUp,
    .mouseMoved: .moved, .mouseEntered: .entered, .mouseExited: .exited,
    .pressure: .pressure, .scroll: .scroll, .swipe: .swipe, .magnify: .magnify, .rotate: .rotate,
    .keyDown: .keyDown, .keyUp: .keyUp, .modifiersChanged: .modifiersChanged, .other: .other,
]

private let pointerKinds: Set<LoomEventKind> = [
    .primaryDown, .primaryDragged, .primaryUp, .secondaryDown, .secondaryDragged, .secondaryUp, .otherDown, .otherDragged, .otherUp, .moved,
]

extension LoomEventKind {
    init(_ kind: PlatformEventKind) { self = eventKinds[kind] ?? .other }
}

extension PlatformEventKind {
    init(_ kind: LoomEventKind) { self = eventKinds.first { $0.value == kind }?.key ?? .other }
}

extension LoomEventPhase {
    init(_ phase: PlatformScrollPhase) {
        switch phase {
        case .none: self = []
        case .mayBegin: self = .mayBegin
        case .began: self = .began
        case .active: self = .changed
        case .ended: self = .ended
        case .cancelled: self = .cancelled
        }
    }
}

extension PlatformScrollPhase {
    init(_ phase: LoomEventPhase) {
        switch phase {
        case []: self = .none
        case .mayBegin: self = .mayBegin
        case .began: self = .began
        case .ended: self = .ended
        case .cancelled: self = .cancelled
        default: self = .active
        }
    }
}

final class HostInputEvent: PlatformInputEvent, LoomInputEvent {
    private(set) var eventKind: LoomEventKind
    private(set) var hostWindow: PlatformWindow?
    private(set) var eventWindow: LoomHostWindow?
    private(set) var eventModifiers: LoomModifierFlags
    private(set) var timestamp: TimeInterval
    private(set) var locationInWindow: CGPoint
    private(set) var clickCount: Int
    let eventPhase: LoomEventPhase
    let eventMomentum: LoomEventPhase
    let rawScrollDelta: (x: Double, y: Double, count: Int)
    let eventNumber: Int
    let deltaX: CGFloat
    let deltaY: CGFloat
    let scrollingDeltaX: CGFloat
    let scrollingDeltaY: CGFloat
    let hasPreciseScrollingDeltas: Bool
    let isDirectionInvertedFromDevice: Bool
    let magnification: CGFloat
    let rotation: Float
    let keyCode: UInt16
    let isARepeat: Bool
    let characters: String?
    let charactersIgnoringModifiers: String?
    let stage: Int
    let isFromHardware: Bool

    init(_ event: PlatformInputEvent) {
        (eventKind, hostWindow, eventWindow) = (LoomEventKind(event.kind), event.hostWindow, event.hostWindow as? LoomHostWindow)
        (eventPhase, eventMomentum) = (LoomEventPhase(event.scrollPhase), LoomEventPhase(event.momentumScrollPhase))
        eventModifiers = LoomModifierFlags(rawValue: event.modifiers.rawValue)
        (timestamp, locationInWindow, clickCount, eventNumber) = (event.timestamp, event.locationInWindow, event.clickCount, 0)
        (deltaX, deltaY, scrollingDeltaX, scrollingDeltaY) = (event.deltaX, event.deltaY, event.scrollingDeltaX, event.scrollingDeltaY)
        rawScrollDelta = (Double(event.scrollingDeltaX), Double(event.scrollingDeltaY), 0)
        (hasPreciseScrollingDeltas, isDirectionInvertedFromDevice) = (event.hasPreciseScrollingDeltas, false)
        (magnification, rotation, keyCode, isARepeat) = (0, 0, event.keyPress ?? 0, event.isARepeat)
        (characters, charactersIgnoringModifiers) = (event.characters, event.charactersIgnoringModifiers)
        (stage, isFromHardware) = (event.stage, event.isFromHardware)
    }

    init(_ event: LoomInputEvent) {
        let known = event as? HostInputEvent
        (eventKind, eventWindow, hostWindow) = (event.eventKind, event.eventWindow, known?.hostWindow ?? event.eventWindow as? PlatformWindow)
        (eventPhase, eventMomentum, eventModifiers) = (event.eventPhase, event.eventMomentum, event.eventModifiers)
        (timestamp, locationInWindow, clickCount, eventNumber) = (event.timestamp, event.locationInWindow, event.clickCount, event.eventNumber)
        (deltaX, deltaY, scrollingDeltaX, scrollingDeltaY) = (event.deltaX, event.deltaY, event.scrollingDeltaX, event.scrollingDeltaY)
        rawScrollDelta = event.rawScrollDelta
        (hasPreciseScrollingDeltas, isDirectionInvertedFromDevice) = (event.hasPreciseScrollingDeltas, event.isDirectionInvertedFromDevice)
        (magnification, rotation, keyCode, isARepeat) = (event.magnification, event.rotation, event.keyCode, event.isARepeat)
        (characters, charactersIgnoringModifiers) = (event.characters, event.charactersIgnoringModifiers)
        (stage, isFromHardware) = (known?.stage ?? 0, known?.isFromHardware ?? false)
    }

    var kind: PlatformEventKind { PlatformEventKind(eventKind) }
    var keyPress: UInt16? { eventKind == .keyDown || eventKind == .keyUp ? keyCode : nil }
    var modifiers: PlatformModifierFlags { PlatformModifierFlags(rawValue: eventModifiers.rawValue) }
    var scrollPhase: PlatformScrollPhase { PlatformScrollPhase(eventPhase) }
    var momentumScrollPhase: PlatformScrollPhase { PlatformScrollPhase(eventMomentum) }

    func placed(at point: CGPoint, in window: PlatformWindow) -> HostInputEvent {
        let copy = HostInputEvent(self as LoomInputEvent)
        (copy.locationInWindow, copy.hostWindow, copy.eventWindow) = (point, window, window as? LoomHostWindow)
        return copy
    }

    func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? {
        guard !modifiers.isDisjoint(with: removed) else { return self }
        guard pointerKinds.subtracting([.otherDown, .otherDragged, .otherUp, .moved]).contains(eventKind) else { return nil }
        let copy = HostInputEvent(self as LoomInputEvent)
        copy.eventModifiers.subtract(LoomModifierFlags(rawValue: removed.rawValue))
        return copy
    }

    func moved(to point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        pointerKinds.contains(eventKind) ? placed(at: point, in: window) : nil
    }

    func replayed(as kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        guard pointerKinds.contains(LoomEventKind(kind)) else { return nil }
        let copy = placed(at: point, in: window)
        (copy.eventKind, copy.timestamp, copy.clickCount) = (LoomEventKind(kind), PlatformClock.now, max(1, clickCount))
        return copy
    }
}
#endif
