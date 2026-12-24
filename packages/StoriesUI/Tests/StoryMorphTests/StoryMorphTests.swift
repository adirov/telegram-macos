import Foundation
import LoomCompiler
import LoomCore
import PlatformServices
@testable import StoryMorph
import XCTest

private struct ScreenMotion: StoryMorphMotion {
    private let runtime: LoomRuntime

    init() {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/StoriesUI/Loom/stories.viewer.motion.loom").standardizedFileURL
        guard let source = try? String(contentsOf: file, encoding: .utf8), let document = try? LoomCompiler.compile(source) else {
            preconditionFailure("The motion of the story viewer doesn't compile")
        }
        runtime = LoomRuntime(document: document, libraries: .standard, trust: .app)
    }

    private func run(_ event: String, _ arguments: [Value]) -> LoomRecord {
        guard runtime.handle(event, arguments), case let .record(result)? = runtime.value(of: "result") else { return LoomRecord() }
        return result
    }

    func fades(_ config: Value, _ openness: Value) -> LoomRecord { run("fades", [config, openness]) }
    func timeline(_ states: Value, _ size: Value, _ config: Value) -> LoomRecord { run("timeline", [states, size, config]) }
}

private let motion = ScreenMotion()

final class StoryMorphSpringTests: XCTestCase {
    private func integrate(_ spring: StoryMorphSpring, x0: Double, v0: Double, until t: Double) -> (x: Double, v: Double) {
        let k = spring.omega * spring.omega
        let c = 2 * spring.damping * spring.omega
        func acceleration(_ x: Double, _ v: Double) -> Double {
            return -k * x - c * v
        }
        var x = x0
        var v = v0
        let dt = 1e-5
        var time = 0.0
        while time < t - dt / 2 {
            let k1x = v, k1v = acceleration(x, v)
            let k2x = v + 0.5 * dt * k1v, k2v = acceleration(x + 0.5 * dt * k1x, v + 0.5 * dt * k1v)
            let k3x = v + 0.5 * dt * k2v, k3v = acceleration(x + 0.5 * dt * k2x, v + 0.5 * dt * k2v)
            let k4x = v + dt * k3v, k4v = acceleration(x + dt * k3x, v + dt * k3v)
            x += dt / 6 * (k1x + 2 * k2x + 2 * k3x + k4x)
            v += dt / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
            time += dt
        }
        return (x, v)
    }

    func testAnalyticSolutionMatchesNumericalIntegration() {
        let springs: [StoryMorphSpring] = [.position, .width, .height, .roundness, .openness, .collapse, StoryMorphSpring(omega: 10, damping: 1.6)]
        for spring in springs {
            for (x0, v0) in [(100.0, 0.0), (-37.5, 800.0), (250.0, -1200.0), (0.0, 300.0)] {
                for t in [0.016, 0.05, 0.13, 0.31, 0.6] {
                    let analytic = spring.solve(t, displacement: x0, velocity: v0)
                    let numeric = self.integrate(spring, x0: x0, v0: v0, until: t)
                    XCTAssertEqual(analytic.x, numeric.x, accuracy: 1e-4, "x \(spring) x0=\(x0) v0=\(v0) t=\(t)")
                    XCTAssertEqual(analytic.v, numeric.v, accuracy: 1e-3, "v \(spring) x0=\(x0) v0=\(v0) t=\(t)")
                }
            }
        }
    }

    private func overshoot(_ spring: StoryMorphSpring) -> Double {
        var minimum = 1.0
        var t = 0.0
        while t < 2 {
            minimum = min(minimum, spring.solve(t, displacement: 1, velocity: 0).x)
            t += 0.0005
        }
        return -minimum
    }

    func testExpandSpringsBounceLikeAContextMenuAndCollapseLandsWithoutBounce() {
        XCTAssertGreaterThan(self.overshoot(.width), 0.01)
        XCTAssertLessThan(self.overshoot(.width), 0.05)
        XCTAssertGreaterThan(self.overshoot(.height), 0.01)
        XCTAssertLessThan(self.overshoot(.height), 0.05)
        XCTAssertLessThan(self.overshoot(.position), 0.012)
        XCTAssertEqual(self.overshoot(.openness), 0, accuracy: 1e-9)
        XCTAssertEqual(self.overshoot(.collapse), 0, accuracy: 1e-9)
    }

    func testSettlingTimeIsTheLastExcursionOutsideTolerance() {
        for spring in [StoryMorphSpring.width, .height, .collapse] {
            let settle = spring.settlingTime(displacement: 600, velocity: 0, tolerance: 0.2)
            XCTAssertGreaterThan(settle, 0.1)
            var t = settle
            while t < settle + 1.5 {
                XCTAssertLessThanOrEqual(abs(spring.solve(t, displacement: 600, velocity: 0).x), 0.2 + 1e-9)
                t += 0.0005
            }
        }
        XCTAssertEqual(StoryMorphSpring.collapse.settlingTime(displacement: 0.1, velocity: 0, tolerance: 0.2), 0)
    }
}

final class StoryMorphPlanTests: XCTestCase {
    let avatar = StoryMorphShape(rect: CGRect(x: 32, y: 410, width: 50, height: 50), cornerRadius: 25)
    let story = StoryMorphShape(rect: CGRect(x: 397.5, y: 20, width: 405, height: 720), cornerRadius: 10)
    let contentSize = CGSize(width: 405, height: 720)

    private func openTimeline(snapshot: Bool = true) -> StoryMorphTimeline {
        let plan = StoryMorphPlan(from: self.avatar.state(openness: 0), to: self.story.state(openness: 1), springs: .expand)
        return StoryMorphTimeline(plan: plan, contentSize: self.contentSize, fades: .opening(hasSnapshot: snapshot), motion: motion)
    }

    func testOpenStartsExactlyOnTheSourceAndEndsExactlyOnTheStory() {
        let timeline = self.openTimeline()
        let first = timeline.samples[0]
        let last = timeline.samples[timeline.samples.count - 1]
        XCTAssertEqual(first.time, 0)
        XCTAssertEqual(first.geometry.bubble, self.avatar.rect)
        XCTAssertEqual(first.geometry.cornerRadius, 25, accuracy: 1e-9)
        XCTAssertEqual(last.time, timeline.plan.duration, accuracy: 1e-12)
        XCTAssertEqual(last.geometry.bubble, self.story.rect)
        XCTAssertEqual(last.geometry.cornerRadius, 10, accuracy: 1e-6)
        XCTAssertEqual(last.geometry.contentScale, 1, accuracy: 1e-9)
        XCTAssertEqual(last.geometry.contentFrame, CGRect(origin: .zero, size: self.contentSize))
        XCTAssertEqual(timeline.keyTimes.first, 0)
        XCTAssertEqual(timeline.keyTimes.last ?? 0, 1, accuracy: 1e-12)
    }

    func testDurationsStayInteractive() {
        let open = self.openTimeline().plan.duration
        XCTAssertGreaterThan(open, 0.35)
        XCTAssertLessThan(open, 0.75)
        let close = StoryMorphPlan(from: self.story.state(openness: 1), to: self.avatar.state(openness: 0), springs: .collapse).duration
        XCTAssertGreaterThan(close, 0.25)
        XCTAssertLessThan(close, 0.5)
    }

    private func covers(_ outer: CGRect, _ inner: CGRect) -> Bool {
        let gaps = [outer.minX - inner.minX, outer.minY - inner.minY, inner.maxX - outer.maxX, inner.maxY - outer.maxY]
        return gaps.allSatisfy { $0 <= 1e-6 }
    }

    func testContentAlwaysFillsTheBubbleWithoutDistortion() {
        for timeline in [self.openTimeline(), StoryMorphTimeline(plan: StoryMorphPlan(from: self.story.state(openness: 1), to: self.avatar.state(openness: 0), springs: .collapse), contentSize: self.contentSize, fades: .opening(hasSnapshot: true), motion: motion)] {
            for sample in timeline.samples {
                let geometry = sample.geometry
                let bounds = CGRect(origin: .zero, size: geometry.bubble.size)
                XCTAssertTrue(covers(geometry.contentFrame, bounds), "gap at t=\(sample.time)")
                XCTAssertEqual(geometry.contentFrame.width / self.contentSize.width, geometry.contentFrame.height / self.contentSize.height, accuracy: 1e-9)
                XCTAssertEqual(geometry.contentFrame.midX, bounds.midX, accuracy: 1e-9)
                XCTAssertEqual(geometry.contentFrame.midY, bounds.midY, accuracy: 1e-9)
                XCTAssertGreaterThanOrEqual(geometry.cornerRadius, 0)
                XCTAssertLessThanOrEqual(geometry.cornerRadius, min(geometry.bubble.width, geometry.bubble.height) / 2 + 1e-9)
                XCTAssertTrue(covers(geometry.snapshotFrame, bounds), "gap at t=\(sample.time)")
            }
        }
    }

    func testBubbleStaysRoundWhileItGrowsThenSettlesWithASmallBounce() {
        let timeline = self.openTimeline()
        let story = self.story.rect
        var maxHeight: CGFloat = 0
        var maxWidth: CGFloat = 0
        var checkedHalfway = false
        for sample in timeline.samples {
            let bubble = sample.geometry.bubble
            maxHeight = max(maxHeight, bubble.height)
            maxWidth = max(maxWidth, bubble.width)
            let progress = (bubble.height - 50) / (story.height - 50)
            if !checkedHalfway, progress >= 0.5 {
                checkedHalfway = true
                let linearRadius = 25 + (10 - 25) * progress
                XCTAssertGreaterThan(sample.geometry.cornerRadius, linearRadius * 2, "the shape should still read as a bubble halfway")
            }
        }
        XCTAssertTrue(checkedHalfway)
        XCTAssertGreaterThan(maxHeight, story.height + 2)
        XCTAssertLessThan(maxHeight, story.height * 1.05)
        XCTAssertGreaterThan(maxWidth, story.width + 2)
        XCTAssertLessThan(maxWidth, story.width * 1.05)
    }

    func testSamplesHaveNoJumpsOrKinks() {
        let timeline = self.openTimeline()
        let samples = timeline.samples
        let travel = max(abs(self.story.rect.midX - self.avatar.rect.midX), abs(self.story.rect.height - self.avatar.rect.height))
        for i in 1 ..< samples.count {
            let a = samples[i - 1].geometry.bubble
            let b = samples[i].geometry.bubble
            let step = max(abs(b.midX - a.midX), abs(b.midY - a.midY), abs(b.width - a.width), abs(b.height - a.height))
            XCTAssertLessThan(step, travel * 0.12, "teleport between samples \(i - 1) and \(i)")
            if i >= 2, i < samples.count - 1 {
                let p = samples[i - 2].geometry.bubble
                let curvature = abs(b.height - 2 * a.height + p.height)
                XCTAssertLessThan(curvature, travel * 0.03, "kink at sample \(i - 1)")
            }
        }
    }

    func testPlanSettlesAndVelocityIsTheDerivative() {
        let plan = self.openTimeline().plan
        XCTAssertEqual(plan.state(at: 0), plan.from)
        XCTAssertEqual(plan.state(at: plan.duration), plan.to)
        var t = plan.duration * 0.98
        while t < plan.duration {
            let state = plan.state(at: t)
            XCTAssertEqual(state.size.height, plan.to.size.height, accuracy: 0.25)
            XCTAssertEqual(state.center.x, plan.to.center.x, accuracy: 0.25)
            t += 0.001
        }
        for t in stride(from: 0.01, to: plan.duration - 0.01, by: 0.037) {
            let h = 1e-6
            let numeric = (plan.state(at: t + h).size.height - plan.state(at: t - h).size.height) / (2 * h)
            XCTAssertEqual(plan.velocity(at: t).size.height, numeric, accuracy: abs(numeric) * 1e-4 + 1e-2)
        }
    }

    func testInterruptedOpenReversesWithContinuousPositionAndVelocity() {
        let open = self.openTimeline().plan
        for interruptAt in [0.02, 0.08, 0.16, 0.3] {
            let state = open.state(at: interruptAt)
            let velocity = open.velocity(at: interruptAt)
            let close = StoryMorphPlan(from: state, to: self.avatar.state(openness: 0), velocity: velocity, springs: .collapse)
            XCTAssertEqual(close.state(at: 0), state)
            XCTAssertEqual(close.velocity(at: 0), velocity)
            let dt = 1.0 / 2000.0
            let after = close.state(at: dt)
            let spring = StoryMorphSprings.collapse.position
            func predicted(_ x: CGFloat, _ v: CGFloat, _ target: CGFloat) -> CGFloat {
                let acceleration = -spring.omega * spring.omega * Double(x - target) - 2 * spring.damping * spring.omega * Double(v)
                return x + CGFloat(Double(v) * dt + 0.5 * acceleration * dt * dt)
            }
            XCTAssertEqual(after.center.x, predicted(state.center.x, velocity.center.x, self.avatar.rect.midX), accuracy: 0.01)
            XCTAssertEqual(after.center.y, predicted(state.center.y, velocity.center.y, self.avatar.rect.midY), accuracy: 0.01)
            XCTAssertEqual(close.state(at: close.duration).rect, self.avatar.rect)
            XCTAssertLessThan(close.duration, 0.6)
        }
    }

    func testDegenerateInputsDoNotProduceBrokenTimelines() {
        let same = StoryMorphPlan(from: self.story.state(openness: 1), to: self.story.state(openness: 1), springs: .collapse)
        XCTAssertEqual(same.duration, 0)
        let timeline = StoryMorphTimeline(plan: same, contentSize: self.contentSize, fades: .opening(hasSnapshot: false), motion: motion)
        XCTAssertEqual(timeline.samples.count, 1)
        XCTAssertEqual(timeline.keyTimes, [0])

        XCTAssertFalse(StoryMorphShape(rect: .zero, cornerRadius: 0).isValid)
        XCTAssertFalse(StoryMorphShape(rect: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), cornerRadius: 0).isValid)
        XCTAssertFalse(StoryMorphShape(rect: CGRect(x: 0, y: 0, width: 10, height: CGFloat.infinity), cornerRadius: 0).isValid)

        let tiny = StoryMorphTimeline(plan: StoryMorphPlan(from: .init(center: .zero, size: CGSize(width: -5, height: 0), roundness: 3, openness: 0), to: .init(center: .zero, size: CGSize(width: -5, height: 0), roundness: 3, openness: 0), springs: .collapse), contentSize: self.contentSize, fades: .opening(hasSnapshot: false), motion: motion).samples[0].geometry
        XCTAssertEqual(tiny.bubble.size, CGSize(width: 1, height: 1))
        XCTAssertEqual(tiny.cornerRadius, 0.5)
        let noContent = StoryMorphTimeline(plan: same, contentSize: .zero, fades: .opening(hasSnapshot: false), motion: motion).samples[0].geometry
        XCTAssertEqual(noContent.contentScale, 1)
    }
}

final class StoryMorphFadeTests: XCTestCase {
    func testOpeningWithAvatarSnapshotCrossfadesTheAvatarIntoTheStory() {
        let fades = StoryMorphFades.opening(hasSnapshot: true)
        XCTAssertEqual(fades.values(openness: 0, motion: motion), .init(snapshot: 1, chrome: 0, bubble: 1, source: 0))
        XCTAssertGreaterThan(fades.values(openness: 0.15, motion: motion).snapshot, 0.6)
        XCTAssertEqual(fades.values(openness: 0.42, motion: motion).snapshot, 0)
        XCTAssertEqual(fades.values(openness: 1, motion: motion), .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        XCTAssertEqual(fades.values(openness: 1.4, motion: motion), fades.values(openness: 1, motion: motion))
        XCTAssertEqual(fades.values(openness: -0.2, motion: motion), fades.values(openness: 0, motion: motion))
    }

    func testOpeningWithoutSnapshotCrossfadesTheRealSource() {
        let fades = StoryMorphFades.opening(hasSnapshot: false)
        XCTAssertEqual(fades.values(openness: 0, motion: motion), .init(snapshot: 0, chrome: 0, bubble: 0, source: 1))
        XCTAssertEqual(fades.values(openness: 1, motion: motion), .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
    }

    func testClosingStartsExactlyWhereTheInterruptedOpeningWas() {
        for openSnapshot in [true, false] {
            for closeSnapshot in [true, false] {
                for hasDestination in [true, false] {
                    for q in stride(from: CGFloat(0.02), through: 1.0, by: 0.07) {
                        let current = StoryMorphFades.opening(hasSnapshot: openSnapshot).values(openness: q, motion: motion)
                        let closing = StoryMorphFades.closing(hasSnapshot: closeSnapshot && hasDestination, hasDestination: hasDestination, startOpenness: q, start: current)
                        let start = closing.values(openness: q, motion: motion)
                        XCTAssertEqual(start.chrome, current.chrome, accuracy: 1e-9)
                        XCTAssertEqual(start.bubble, current.bubble, accuracy: 1e-9)
                        if closeSnapshot && hasDestination || !hasDestination {
                            XCTAssertEqual(start.snapshot, current.snapshot, accuracy: 1e-9)
                        }
                        if hasDestination && !closeSnapshot {
                            XCTAssertEqual(start.source, current.source, accuracy: 1e-9)
                        }
                        let end = closing.values(openness: 0, motion: motion)
                        XCTAssertEqual(end.chrome, 0, accuracy: 1e-9)
                        if !hasDestination {
                            XCTAssertEqual(end.bubble, 0, accuracy: 1e-9)
                        } else if closeSnapshot {
                            XCTAssertEqual(end.snapshot, 1, accuracy: 1e-9)
                            XCTAssertEqual(end.bubble, 1, accuracy: 1e-9)
                        } else {
                            XCTAssertEqual(end.bubble, 0, accuracy: 1e-9)
                            XCTAssertEqual(end.source, 1, accuracy: 1e-9)
                        }
                    }
                }
            }
        }
    }

    func testClosingFromRestHidesChromeFirstAndRevealsTheAvatarLast() {
        let closing = StoryMorphFades.closing(hasSnapshot: true, hasDestination: true, startOpenness: 1, start: .init(snapshot: 0, chrome: 1, bubble: 1, source: 0))
        XCTAssertEqual(closing.values(openness: 0.7, motion: motion).chrome, 0)
        XCTAssertEqual(closing.values(openness: 0.5, motion: motion).snapshot, 0)
        XCTAssertGreaterThan(closing.values(openness: 0.2, motion: motion).snapshot, 0.3)
        XCTAssertEqual(closing.values(openness: 0, motion: motion).snapshot, 1)
    }
}

final class StoryMorphImageShapeTests: XCTestCase {
    private func image(side: Int, radius: Double) -> PlatformImage? {
        var bytes: [UInt8] = []
        for y in 0 ..< side {
            for x in 0 ..< side {
                let (px, py, end) = (Double(x) + 0.5, Double(y) + 0.5, Double(side) - radius)
                let distance = hypot(px - min(max(px, radius), end), py - min(max(py, radius), end))
                bytes += [UInt8](repeating: UInt8(max(0, min(1, radius - distance + 0.5)) * 255), count: 4)
            }
        }
        if radius == 0 { bytes = [UInt8](repeating: 255, count: side * side * 4) }
        return PlatformImage(width: side, height: side, pixels: PlatformPixels(premultipliedRGBA: Data(bytes)))
    }

    private func detected(side: Int, radius: Double, shown: CGFloat = 50) throws -> CGFloat {
        let image = try XCTUnwrap(image(side: side, radius: radius))
        return try XCTUnwrap(StoryMorphImageShape.cornerRadius(of: image, displaySize: CGSize(width: shown, height: shown)))
    }

    func testDetectsCircleForumAndSquareShapes() throws {
        XCTAssertEqual(try detected(side: 100, radius: 50), 25, accuracy: 0.8)
        XCTAssertEqual(try detected(side: 100, radius: 25), 12.5, accuracy: 0.8)
        XCTAssertEqual(try detected(side: 168, radius: 56, shown: 56), 18.67, accuracy: 0.8)
        XCTAssertEqual(try detected(side: 100, radius: 0), 0, accuracy: 0.8)
    }

    func testTransparentImageHasNoShape() throws {
        let empty = try XCTUnwrap(PlatformImage(width: 10, height: 10, pixels: PlatformPixels(premultipliedRGBA: Data(count: 400))))
        XCTAssertNil(StoryMorphImageShape.cornerRadius(of: empty, displaySize: CGSize(width: 50, height: 50)))
    }
}
