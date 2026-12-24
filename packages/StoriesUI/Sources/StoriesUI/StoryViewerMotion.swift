import InputDataUI
import LoomCore
import StoryMorph

let storyViewerMotion = LoomMotionPlan("stories.viewer.motion", bundle: .module)

extension LoomMotionPlan: StoryMorphMotion {
    package func fades(_ config: Value, _ openness: Value) -> LoomRecord { self("fades", config, openness) }
    package func timeline(_ states: Value, _ size: Value, _ config: Value) -> LoomRecord { self("timeline", states, size, config) }
}
