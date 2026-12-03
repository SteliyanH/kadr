import AVFoundation
import CoreImage
import CoreMedia

/// The work `KadrVideoCompositor` does to one clip's frames before placing them: the
/// clip's filters, then its ``Compositor``s.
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
    /// The source time filter animations count from: the clip's trim start.
    let sourceStart: CMTime

    /// How the source is turned upright. Filled in once the composition is built.
    var orientation: SourceOrientation?
    /// Composition time to source time, from the composition track's segments. Filled
    /// in once the composition is built; speed changes make it more than an offset.
    var timeMappings: [CMTimeMapping] = []

    init(range: CMTimeRange, clip: VideoClip) {
        self.range = range
        self.filters = clip.filters
        // Padded to the filters, as the pre-render pass did.
        var animations = clip.filterAnimations
        if animations.count < clip.filters.count {
            animations += Array(repeating: nil, count: clip.filters.count - animations.count)
        }
        self.filterAnimations = Array(animations.prefix(clip.filters.count))
        self.compositors = clip.compositors
        self.sourceStart = clip.trimRange?.start ?? .zero
    }

    /// Whether a clip has work for the compositor.
    static func isNeeded(for clip: VideoClip) -> Bool {
        !clip.filters.isEmpty || !clip.compositors.isEmpty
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
    func apply(to raw: CIImage, at time: CMTime, renderSize: CGSize) -> CIImage {
        let stored = raw.extent.size
        let orientation = orientation ?? SourceOrientation(preferredTransform: .identity, naturalSize: stored)
        let upright = orientation.displaySize.width > 0 ? orientation.displaySize : stored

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
        // The pre-render wrote a frame of the source's size, so anything a filter or a
        // compositor drew outside it was cut off; it still is.
        return image
            .cropped(to: CGRect(origin: .zero, size: upright))
            .transformed(by: toUpright.inverted())
    }
}
