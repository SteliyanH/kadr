import AVFoundation
import CoreImage
import CoreMedia

/// The work `KadrVideoCompositor` does to one clip's frames before placing them: the
/// clip's filters, then its ``Compositor``s, then its ``VideoEffect``s.
///
/// Before 1.5 this ran in a pre-render pass, which re-encoded the whole source file to
/// an 8-bit H.264 intermediate before the composition was built, for preview and
/// thumbnails as well as export. Running it per frame in the compositor costs no encode.
///
/// Filters and compositors see the frame upright, at the source's on-screen size, as
/// they did in the pre-render pass, and filter animations are evaluated at the same
/// time they were: the source time since the clip's trim start. A ``Compositor`` gets
/// the composition time and the canvas size in its ``CompositorContext``, as its
/// documentation always said (the pre-render pass gave it source time and size).
struct LayerWork: Sendable {
    /// The composition time this clip occupies on its track.
    let range: CMTimeRange
    let filters: [Filter]
    let filterAnimations: [Animation<Double>?]
    let compositors: [any Compositor]
    /// The clip's effects, as attached, and once prepared, their renderers.
    let effects: [any VideoEffect]
    var renderers: [any VideoEffectRenderer] = []
    /// What the effects are prepared for.
    let clipInfo: EffectClipInfo
    /// The source time filter animations count from: the clip's trim start.
    let sourceStart: CMTime
    /// For a renderable clip, what draws its frames in place of its placeholder.
    let frameSource: (any ClipFrameSource)?

    /// How the source is turned upright. Filled in once the composition is built.
    var orientation: SourceOrientation?
    /// The size of the region the clip is placed in, when it's in one: the frame its
    /// effects and compositors see. Added in 1.6.
    var layoutSize: CGSize?
    /// Whether the clip is fitted into that frame, so it shows whole: then the frame
    /// its effects see is the picture's own shape. Added in 1.6.
    var fits = false

    /// Lays the work out as `span` says, or over the whole frame without one.
    mutating func lay(out span: LayoutSpan?) {
        layoutSize = span?.rect.size
        fits = span?.fit != nil
    }
    /// Composition time to source time, from the composition track's segments. Filled
    /// in once the composition is built; speed changes make it more than an offset.
    var timeMappings: [CMTimeMapping] = []

    init(range: CMTimeRange, clip: any Clip) {
        self.range = range
        let video = clip as? VideoClip
        let filters = video?.filters ?? []
        self.filters = filters
        // Padded to the filters, as the pre-render pass did.
        var animations = video?.filterAnimations ?? []
        if animations.count < filters.count {
            animations += Array(repeating: nil, count: filters.count - animations.count)
        }
        self.filterAnimations = Array(animations.prefix(filters.count))
        self.compositors = video?.compositors ?? []
        self.effects = Self.effects(of: clip)
        self.sourceStart = video?.trimRange?.start ?? .zero
        self.frameSource = (clip as? PreparedRenderable)?.source
        self.clipInfo = EffectClipInfo(
            id: clip.clipID, duration: range.duration,
            sourceURL: video?.url, sourceTimeRange: video?.trimRange
        )
    }

    /// The effects attached to a clip of any kind that takes them.
    static func effects(of clip: any Clip) -> [any VideoEffect] {
        switch clip {
        case let video as VideoClip: video.effects
        case let image as ImageClip: image.effects
        case let title as TitleSequence: title.effects
        default: []
        }
    }

    /// Whether a clip has work for the compositor.
    static func isNeeded(for clip: any Clip) -> Bool {
        if clip is PreparedRenderable { return true }
        if let video = clip as? VideoClip, !video.filters.isEmpty || !video.compositors.isEmpty { return true }
        return !effects(of: clip).isEmpty
    }

    /// Prepares the clip's effects. Called once the composition is built.
    mutating func prepare(in setup: EffectSetup) async throws {
        var renderers: [any VideoEffectRenderer] = []
        for effect in effects {
            renderers.append(try await effect.prepare(for: .clip(clipInfo), in: setup))
        }
        self.renderers = renderers
    }

    /// The source time since the trim start at composition time `time`.
    func clipTime(at time: CMTime) -> CMTime {
        guard let mapping = timeMappings.first(where: { $0.target.containsTime(time) }),
              mapping.target.duration.seconds > 0 else {
            return CMTimeSubtract(time, range.start)
        }
        let progress = CMTimeSubtract(time, mapping.target.start).seconds / mapping.target.duration.seconds
        let source = mapping.source.start.seconds + progress * mapping.source.duration.seconds
        return CMTime(seconds: source - sourceStart.seconds, preferredTimescale: 600)
    }

    /// `raw`, a source frame as stored, with the work applied, still as stored so the
    /// layer instruction's geometry places it as before.
    func apply(to raw: CIImage, at time: CMTime, renderSize frameSize: CGSize) -> CIImage {
        var raw = raw
        // What the clip fills: its region, or the whole frame.
        var renderSize = layoutSize ?? frameSize
        if let frameSource {
            // The renderable's frame, at the placeholder's size, which is its own.
            let placeholder = raw.extent
            let frame = frameSource.frame(at: CMTimeSubtract(time, range.start), context: EffectContext(
                time: CMTimeSubtract(time, range.start), compositionTime: time,
                duration: range.duration, renderSize: renderSize
            ))
            raw = frame.cropped(to: placeholder).composited(over: CIImage(color: .clear).cropped(to: placeholder))
        }
        let stored = raw.extent.size
        let orientation = orientation ?? SourceOrientation(preferredTransform: .identity, naturalSize: stored)
        let upright = orientation.displaySize.width > 0 ? orientation.displaySize : stored
        // A fitted clip shows whole: its frame is its picture, at the size it's drawn.
        if fits, upright.width > 0, upright.height > 0 {
            let scale = min(renderSize.width / upright.width, renderSize.height / upright.height)
            renderSize = CGSize(width: upright.width * scale, height: upright.height * scale)
        }

        // `SourceOrientation.transform` works in top-left-origin coordinates and Core
        // Image in bottom-left-origin ones, so it's conjugated by a flip on each side.
        let toTopDown = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: stored.height)
        let toBottomUp = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: upright.height)
        let toUpright = toTopDown.concatenating(orientation.transform).concatenating(toBottomUp)

        var image = raw.transformed(by: toUpright)
        if !filters.isEmpty {
            let animated = filterAnimations.contains { $0 != nil }
            let clipTime = animated ? clipTime(at: time) : .zero
            for (index, filter) in filters.enumerated() {
                if let animation = filterAnimations[index], let scalar = animation.value(at: clipTime) {
                    image = filter.withScalar(scalar).apply(to: image)
                } else {
                    image = filter.apply(to: image)
                }
            }
        }
        if !compositors.isEmpty {
            let context = CompositorContext(time: time, renderSize: renderSize)
            for compositor in compositors {
                image = compositor.process(image: image, context: context)
            }
        }
        if !renderers.isEmpty {
            let context = EffectContext(
                time: CMTimeSubtract(time, range.start), compositionTime: time,
                duration: range.duration, renderSize: renderSize
            )
            for renderer in renderers {
                image = renderer.render(image, context: context)
            }
        }
        // The pre-render wrote a frame of the source's size, so anything a filter or a
        // compositor drew outside it was cut off; it still is.
        return image
            .cropped(to: CGRect(origin: .zero, size: upright))
            .transformed(by: toUpright.inverted())
    }
}
