import Foundation
import LoomCore
import PlatformServices

package protocol StoryMorphMotion {
    func fades(_ config: Value, _ openness: Value) -> LoomRecord
    func timeline(_ states: Value, _ size: Value, _ config: Value) -> LoomRecord
}

package struct StoryMorphSpring: Equatable {
    package var omega: Double
    package var damping: Double

    package init(omega: Double, damping: Double) {
        (self.omega, self.damping) = (omega, damping)
    }

    package static let position = StoryMorphSpring(omega: 21.0, damping: 0.84)
    package static let width = StoryMorphSpring(omega: 22.5, damping: 0.74)
    package static let height = StoryMorphSpring(omega: 19.0, damping: 0.76)
    package static let roundness = StoryMorphSpring(omega: 15.0, damping: 0.92)
    package static let openness = StoryMorphSpring(omega: 21.0, damping: 1.0)
    package static let collapse = StoryMorphSpring(omega: 23.56, damping: 1.0)

    package func solve(_ t: Double, displacement x0: Double, velocity v0: Double) -> (x: Double, v: Double) {
        if t <= 0 {
            return (x0, v0)
        }
        let w = self.omega
        let z = self.damping
        if z < 1.0 - 1e-6 {
            let wd = w * (1.0 - z * z).squareRoot()
            let e = exp(-z * w * t)
            let a = x0
            let b = (v0 + z * w * x0) / wd
            let c = cos(wd * t)
            let s = sin(wd * t)
            let x = e * (a * c + b * s)
            let v = e * ((b * wd - z * w * a) * c - (a * wd + z * w * b) * s)
            return (x, v)
        } else if z > 1.0 + 1e-6 {
            let r = w * (z * z - 1.0).squareRoot()
            let r1 = -z * w + r
            let r2 = -z * w - r
            let c2 = (v0 - r1 * x0) / (r2 - r1)
            let c1 = x0 - c2
            let e1 = exp(r1 * t)
            let e2 = exp(r2 * t)
            return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2)
        } else {
            let e = exp(-w * t)
            let b = v0 + w * x0
            let x = (x0 + b * t) * e
            let v = (b - w * (x0 + b * t)) * e
            return (x, v)
        }
    }

    package func settlingTime(displacement x0: Double, velocity v0: Double, tolerance: Double) -> Double {
        if abs(x0) <= tolerance && abs(v0) * StoryMorphSampling.step <= tolerance {
            return 0
        }
        let step = StoryMorphSampling.step / 4.0
        var lastOutside: Double = 0
        var t: Double = 0
        while t <= StoryMorphSampling.maximumDuration {
            if abs(self.solve(t, displacement: x0, velocity: v0).x) > tolerance {
                lastOutside = t
            }
            t += step
        }
        return min(StoryMorphSampling.maximumDuration, lastOutside + step)
    }
}

package struct StoryMorphChannel: Equatable {
    package var from: Double
    package var to: Double
    package var velocity: Double
    package var spring: StoryMorphSpring
    package var tolerance: Double

    package func value(at t: Double) -> Double {
        return self.to + self.spring.solve(t, displacement: self.from - self.to, velocity: self.velocity).x
    }

    package func velocity(at t: Double) -> Double {
        return self.spring.solve(t, displacement: self.from - self.to, velocity: self.velocity).v
    }

    package var settlingTime: Double {
        return self.spring.settlingTime(displacement: self.from - self.to, velocity: self.velocity, tolerance: self.tolerance)
    }
}

package struct StoryMorphShape: Equatable {
    package var rect: CGRect
    package var cornerRadius: CGFloat

    package init(rect: CGRect, cornerRadius: CGFloat) {
        (self.rect, self.cornerRadius) = (rect, cornerRadius)
    }

    package var roundness: CGFloat {
        let half = min(self.rect.width, self.rect.height) / 2.0
        if half <= 0 {
            return 0
        }
        return max(0, min(1, self.cornerRadius / half))
    }

    package var isValid: Bool {
        let values = [self.rect.minX, self.rect.minY, self.rect.width, self.rect.height, self.cornerRadius]
        return values.allSatisfy { $0.isFinite } && self.rect.width >= 1 && self.rect.height >= 1
    }

    package func state(openness: CGFloat) -> StoryMorphState {
        return StoryMorphState(center: CGPoint(x: self.rect.midX, y: self.rect.midY), size: self.rect.size, roundness: self.roundness, openness: openness)
    }
}

package struct StoryMorphState: Equatable {
    package var center: CGPoint
    package var size: CGSize
    package var roundness: CGFloat
    package var openness: CGFloat

    package init(center: CGPoint, size: CGSize, roundness: CGFloat, openness: CGFloat) {
        (self.center, self.size, self.roundness, self.openness) = (center, size, roundness, openness)
    }

    package var rect: CGRect {
        return CGRect(x: self.center.x - self.size.width / 2.0, y: self.center.y - self.size.height / 2.0, width: self.size.width, height: self.size.height)
    }
}

package struct StoryMorphVelocity: Equatable {
    package var center: CGPoint
    package var size: CGSize
    package var roundness: CGFloat
    package var openness: CGFloat

    package static let zero = StoryMorphVelocity(center: .zero, size: .zero, roundness: 0, openness: 0)
}

package struct StoryMorphSprings: Equatable {
    package var position: StoryMorphSpring
    package var width: StoryMorphSpring
    package var height: StoryMorphSpring
    package var roundness: StoryMorphSpring
    package var openness: StoryMorphSpring

    package static let expand = StoryMorphSprings(position: .position, width: .width, height: .height, roundness: .roundness, openness: .openness)
    package static let collapse = StoryMorphSprings(position: .collapse, width: .collapse, height: .collapse, roundness: .collapse, openness: .collapse)
}

package struct StoryMorphPlan: Equatable {
    package static let geometryTolerance: Double = 0.2
    package static let unitTolerance: Double = 0.002

    package let centerX: StoryMorphChannel
    package let centerY: StoryMorphChannel
    package let width: StoryMorphChannel
    package let height: StoryMorphChannel
    package let roundness: StoryMorphChannel
    package let openness: StoryMorphChannel
    package let duration: Double
    package let from: StoryMorphState
    package let to: StoryMorphState

    package init(from: StoryMorphState, to: StoryMorphState, velocity: StoryMorphVelocity = .zero, springs: StoryMorphSprings) {
        self.from = from
        self.to = to
        let geometry = StoryMorphPlan.geometryTolerance
        let unit = StoryMorphPlan.unitTolerance
        self.centerX = StoryMorphChannel(from: Double(from.center.x), to: Double(to.center.x), velocity: Double(velocity.center.x), spring: springs.position, tolerance: geometry)
        self.centerY = StoryMorphChannel(from: Double(from.center.y), to: Double(to.center.y), velocity: Double(velocity.center.y), spring: springs.position, tolerance: geometry)
        self.width = StoryMorphChannel(from: Double(from.size.width), to: Double(to.size.width), velocity: Double(velocity.size.width), spring: springs.width, tolerance: geometry)
        self.height = StoryMorphChannel(from: Double(from.size.height), to: Double(to.size.height), velocity: Double(velocity.size.height), spring: springs.height, tolerance: geometry)
        self.roundness = StoryMorphChannel(from: Double(from.roundness), to: Double(to.roundness), velocity: Double(velocity.roundness), spring: springs.roundness, tolerance: unit)
        self.openness = StoryMorphChannel(from: Double(from.openness), to: Double(to.openness), velocity: Double(velocity.openness), spring: springs.openness, tolerance: unit)
        self.duration = [self.centerX, self.centerY, self.width, self.height, self.roundness, self.openness].map { $0.settlingTime }.max() ?? 0
    }

    package func state(at t: Double) -> StoryMorphState {
        if t <= 0 {
            return self.from
        }
        if t >= self.duration {
            return self.to
        }
        return StoryMorphState(
            center: CGPoint(x: self.centerX.value(at: t), y: self.centerY.value(at: t)),
            size: CGSize(width: max(1, self.width.value(at: t)), height: max(1, self.height.value(at: t))),
            roundness: CGFloat(self.roundness.value(at: t)),
            openness: CGFloat(self.openness.value(at: t))
        )
    }

    package func velocity(at t: Double) -> StoryMorphVelocity {
        if t >= self.duration {
            return .zero
        }
        return StoryMorphVelocity(
            center: CGPoint(x: self.centerX.velocity(at: t), y: self.centerY.velocity(at: t)),
            size: CGSize(width: self.width.velocity(at: t), height: self.height.velocity(at: t)),
            roundness: CGFloat(self.roundness.velocity(at: t)),
            openness: CGFloat(self.openness.velocity(at: t))
        )
    }
}

package struct StoryMorphGeometry: Equatable {
    package let bubble: CGRect
    package let cornerRadius: CGFloat
    package let contentScale: CGFloat
    package let contentFrame: CGRect
    package let snapshotFrame: CGRect

    package init(_ frame: LoomRecord) {
        func rect(_ name: String) -> CGRect {
            guard let a = frame[name]?.asList, a.count == 4 else { return .zero }
            return CGRect(x: a[0].asDouble ?? 0, y: a[1].asDouble ?? 0, width: a[2].asDouble ?? 0, height: a[3].asDouble ?? 0)
        }
        bubble = rect("bubble")
        cornerRadius = frame["radius"]?.asDouble ?? 0
        contentScale = frame["scale"]?.asDouble ?? 1
        contentFrame = rect("content")
        snapshotFrame = rect("snapshot")
    }
}

private extension StoryMorphState {
    var motionValue: Value {
        [.double(center.x), .double(center.y), .double(size.width), .double(size.height), .double(roundness), .double(openness)]
    }
}

package struct StoryMorphFades {
    package let config: Value

    package struct Values: Equatable {
        package var snapshot: CGFloat
        package var chrome: CGFloat
        package var bubble: CGFloat
        package var source: CGFloat

        package init(snapshot: CGFloat, chrome: CGFloat, bubble: CGFloat, source: CGFloat) {
            (self.snapshot, self.chrome, self.bubble, self.source) = (snapshot, chrome, bubble, source)
        }

        package var motionValue: Value {
            [.double(snapshot), .double(chrome), .double(bubble), .double(source)]
        }

        package static func decode(_ value: Value?) -> Values {
            guard let a = value?.asList, a.count == 4 else { return Values(snapshot: 0, chrome: 1, bubble: 1, source: 0) }
            return Values(snapshot: a[0].asDouble ?? 0, chrome: a[1].asDouble ?? 0, bubble: a[2].asDouble ?? 0, source: a[3].asDouble ?? 0)
        }
    }

    package func values(openness: CGFloat, motion: StoryMorphMotion) -> Values {
        Values.decode(motion.fades(config, .double(openness))["values"])
    }

    package static func opening(hasSnapshot: Bool, startOpenness: CGFloat = 0, start: Values? = nil) -> StoryMorphFades {
        StoryMorphFades(config: ["opening": true, "snapshot": .bool(hasSnapshot), "start": .double(startOpenness), "initial": start?.motionValue ?? .null])
    }

    package static func closing(hasSnapshot: Bool, hasDestination: Bool, startOpenness: CGFloat, start: Values) -> StoryMorphFades {
        StoryMorphFades(config: ["opening": false, "snapshot": .bool(hasSnapshot), "destination": .bool(hasDestination), "start": .double(startOpenness), "initial": start.motionValue])
    }
}

package enum StoryMorphSampling {
    package static let step: Double = 1.0 / 120.0
    package static let maximumDuration: Double = 2.0

    package static func times(duration: Double) -> [Double] {
        if duration <= 0 {
            return [0]
        }
        let count = max(1, Int((duration / self.step).rounded(.up)))
        return (0 ... count).map { min(duration, Double($0) * self.step) }
    }
}

package struct StoryMorphSample: Equatable {
    package let time: Double
    package let geometry: StoryMorphGeometry
    package let fades: StoryMorphFades.Values
}

package struct StoryMorphTimeline {
    package let plan: StoryMorphPlan
    package let samples: [StoryMorphSample]
    package let frames: Value

    package init(plan: StoryMorphPlan, contentSize: CGSize, fades: StoryMorphFades, motion: StoryMorphMotion) {
        self.plan = plan
        let times = StoryMorphSampling.times(duration: plan.duration)
        let states = times.map { plan.state(at: $0).motionValue }
        let result = motion.timeline(.list(states), [.double(contentSize.width), .double(contentSize.height)], fades.config)
        frames = result["frames"] ?? .null
        samples = zip(times, frames.asList ?? []).compactMap { time, value in
            guard case let .record(frame) = value else { return nil }
            return StoryMorphSample(time: time, geometry: StoryMorphGeometry(frame), fades: .decode(frame["fades"]))
        }
    }

    package var keyTimes: [Double] {
        let duration = self.plan.duration
        if duration <= 0 {
            return [0]
        }
        return self.samples.map { $0.time / duration }
    }
}

package enum StoryMorphImageShape {
    package static func cornerRadius(of image: PlatformImage, displaySize: CGSize) -> CGFloat? {
        let side = 128
        guard displaySize.width > 0, displaySize.height > 0, let sampled = image.pixels(width: side, height: side) else {
            return nil
        }
        let pixels = [UInt8](sampled.premultipliedRGBA)
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            return pixels[(y * side + x) * 4 + 3]
        }
        let center = side / 2
        if alpha(center, center) < 128 {
            return nil
        }
        var corners: [Int] = []
        for (dx, dy, x0, y0) in [(1, 1, 0, 0), (-1, 1, side - 1, 0), (1, -1, 0, side - 1), (-1, -1, side - 1, side - 1)] {
            var step = 0
            while step < center, alpha(x0 + dx * step, y0 + dy * step) < 128 {
                step += 1
            }
            corners.append(step)
        }
        let inset = CGFloat(corners.max() ?? 0) / CGFloat(side)
        let diagonal: CGFloat = 1.0 - 1.0 / 2.0.squareRoot()
        let half = min(displaySize.width, displaySize.height) / 2.0
        let radius = inset * min(displaySize.width, displaySize.height) / diagonal
        return min(half, max(0, radius))
    }
}
