import Foundation
import Colors
import LoomUI
import PlatformServices

public struct TextureRegion: Equatable {
    public var rect: CGRect
}

public final class InteractiveDiamondView {
    public struct MotionState {
        public let rotation: CGFloat
        public let time: CFTimeInterval
        public let transferEnergy: CGFloat?
    }

    public enum Appearance: UInt32, CaseIterable, Sendable { case blue, white, cool }
    public enum ExpansionStyle { case centered, downward, wallet }
    public enum AnimationMode: Equatable { case continuous, lottie(loop: Bool) }

    private let host: LoomHostView
    public lazy var slot = LoomViewSlot(host, owner: self)
    public let isExpanded = false
    public var onExpansionChanged: ((Bool) -> Void)?
    public var onLanding: ((CGFloat) -> Void)?
    public var onMotionUpdated: ((MotionState?) -> Void)?
    public var isInteractionEnabled = true
    public var isRenderingEnabled = false
    public var starContainer: CGRect?

    public init(frame: CGRect) { host = LoomHostView(frame: frame) }

    public static func refraction(image: PlatformImage) -> TextureRegion? { nil }
    public static func refraction(mask: LoomGlyphMask) -> TextureRegion? { nil }
    public func updateRefractionSource(_ source: TextureRegion?) {}
    public func updateWalletTilt(pitch: CGFloat, roll: CGFloat, scale: CGFloat, leftInset: CGFloat) {}
    public func updateOpeningScale(_ scale: CGFloat?) {}
    public func spin(_ velocity: Float, decay: Float) {}
    public func prepareForWalletTransfer() {}
    public func setTint(_ color: PlatformColor?, amount: CGFloat) {}
    public func updateWalletTransfer(width: CGFloat, rotationSpeed: Float, completion: Bool, isDark: Bool, appearance: Appearance = .blue) {}
    public func pushFromBelow(strength: Float = 1) {}
    public func updateTransferState(isSending: Bool, animateCompletion: Bool) {}
    public func beginReceivingTransfer(at startTime: CFTimeInterval, completionDelay: Double) {}
    public func endReceivingTransfer() {}
    public func update(size: CGSize, diamondWidth: CGFloat, isVisible: Bool, lightBackground: Bool, appearance: Appearance = .blue, expansionStyle: ExpansionStyle = .centered, expandedCenter: CGPoint? = nil, animationMode: AnimationMode = .continuous, animateOnAppear: Bool = false, tapToSpin: Bool = false, metricsScale: CGFloat = 1) {}
}
