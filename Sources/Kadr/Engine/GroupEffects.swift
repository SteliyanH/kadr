import CoreImage
import CoreMedia

/// Effects on a group of layers rather than one clip: a ``Track``'s clips composited
/// together, or the whole video. They draw on the video's frame, after the group's
/// clips are placed. Added in 1.5.
struct GroupEffects: Sendable {
    /// The composition time the group occupies.
    let range: CMTimeRange
    let effects: [any VideoEffect]
    let target: EffectTarget
    var renderers: [any VideoEffectRenderer] = []

    init(range: CMTimeRange, effects: [any VideoEffect], target: EffectTarget) {
        self.range = range
        self.effects = effects
        self.target = target
    }

    mutating func prepare(in setup: EffectSetup) async throws {
        var renderers: [any VideoEffectRenderer] = []
        for effect in effects {
            renderers.append(try await effect.prepare(for: target, in: setup))
        }
        self.renderers = renderers
    }

    /// `image`, on the video's frame, with the effects applied while the group plays.
    func apply(to image: CIImage, at time: CMTime, renderSize: CGSize) -> CIImage {
        guard range.containsTime(time) else { return image }
        let context = EffectContext(
            time: CMTimeSubtract(time, range.start), compositionTime: time,
            duration: range.duration, renderSize: renderSize
        )
        let frame = CGRect(origin: .zero, size: renderSize)
        return renderers.reduce(image) { $1.render($0, context: context) }.cropped(to: frame)
    }
}
