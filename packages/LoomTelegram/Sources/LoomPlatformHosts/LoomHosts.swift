#if !canImport(CoreGraphics)
import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices

private let deliveredKinds: Set<LoomEventKind> = [
    .primaryDown, .primaryDragged, .primaryUp, .moved, .exited, .scroll, .pressure, .magnify, .smartMagnify, .keyDown,
]

extension LoomHostView: @retroactive PlatformHost {
    public var exposedBounds: CGRect { visibleRect }
    public var isConcealed: Bool { isHiddenOrHasHiddenAncestor }
    public var hostWindow: PlatformWindow? { window }
    public var parentHost: PlatformHost? { superview }
    public var subhosts: [PlatformHost] { subviews }
    public var compositingSurface: PlatformSurface? { layer }
    public func isWithin(_ ancestor: PlatformHost) -> Bool { (ancestor as? LoomHostView).map(isDescendant(of:)) ?? false }
    public func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { convert(point, to: target as? LoomHostView) }
    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { convert(point, from: source as? LoomHostView) }
    public func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { convert(rect, to: target as? LoomHostView) }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { convert(rect, from: source as? LoomHostView) }
    public func host(at point: CGPoint) -> PlatformHost? { hitTest(point) }

    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {
        guard let slot = slot as? LoomHostView else { return }
        if let sibling { addSubview(slot, positioned: .below, relativeTo: sibling as? LoomHostView) } else { addSubview(slot) }
    }

    public func deliver(_ event: PlatformInputEvent) {
        let event: LoomInputEvent = event.loomEvent
        if deliveredKinds.contains(event.eventKind) { deliver(event) }
    }

    public func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
        let clip = sequence(first: self) { $0.superview }.dropFirst().lazy.compactMap { $0 as? ScrollView }.first?.contentView
        var hosts: [LoomHostView] = []
        for host in [self, superview, clip].compactMap({ $0 }) + (clip?.subviews ?? []) where !hosts.contains(where: { $0 === host }) { hosts.append(host) }
        let observations = hosts.map { NotificationCenter.default.observe([Self.frameDidChangeNotification], object: $0, changed) }
        return PlatformBlockObservation { observations.forEach { $0.cancel() } }
    }

    public func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation {
        NotificationCenter.default.observe([Self.didMoveToWindowNotification], object: self) { [weak self] in
            if let self { changed(self.hostWindow) }
        }
    }
}

extension LoomViewWindow: @retroactive PlatformWindow {
    public var contentHost: PlatformHost? { contentView }
    public var pointerLocation: CGPoint { mouseLocationOutsideOfEventStream }
    public var isExposed: Bool { isVisible && isOccluded != true }
    @_disfavoredOverload public var isFullScreen: Bool { (isFullScreen as Bool?) == true }
    public func setTitle(_ title: String) { self.title = title }
    public func convertToScreen(_ rect: CGRect) -> CGRect { CGRect(origin: convertPoint(toScreen: rect.origin), size: rect.size) }
    public func convertFromScreen(_ rect: CGRect) -> CGRect { CGRect(origin: convertPoint(fromScreen: rect.origin), size: rect.size) }
    public func host(at point: CGPoint) -> PlatformHost? { contentView?.hitTest(point) }

    public func hasFocus(in host: PlatformHost) -> Bool {
        (focusTarget as? LoomHostView ?? (focusTarget as? LoomViewInput)?.view)?.isWithin(host) == true
    }

    public func deliverScroll(_ event: PlatformInputEvent, at screenPoint: CGPoint) {
        let point = convertPoint(fromScreen: screenPoint)
        contentView?.hitTest(point)?.deliver(HostInputEvent(event.loomEvent).placed(at: point, in: self) as LoomInputEvent)
    }

    public func observeFocus(_ changed: @escaping () -> Void) -> PlatformObservation {
        NotificationCenter.default.observe([Self.didChangeFocusNotification], object: self, changed)
    }
}

extension SimpleLayer: @retroactive PlatformSurface {
    private var shown: SimpleLayer { presentation() ?? self }
    public var isShown: Bool { !shown.isHidden }
    @_disfavoredOverload public var shownOpacity: Float { shown.opacity }
    public var fillAlpha: CGFloat { CGFloat(shown.backgroundColor?.alpha ?? 0) }
    public var hasContents: Bool { contents != nil }
    public var parentSurface: PlatformSurface? { superlayer }
    public var childSurfaces: [PlatformSurface] { sublayers ?? [] }
}
#endif
