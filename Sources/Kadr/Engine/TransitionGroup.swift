import CoreGraphics
import CoreImage
import CoreMedia

/// A run of clips with transitions on the multi-track route, drawn by
/// `KadrVideoCompositor` as one layer: the video's chain, or a ``Track``. Added in 1.5.
///
/// Its clips alternate between two composition tracks, as on the transitions route.
/// For each frame, every clip playing is placed on the canvas (the preset's frame,
/// before the video's crop) over black. The transition between two clips draws them
/// into one image. The Track's effects and opacity apply, and the result is cropped and
/// handed on as one input, wherever the piece sits in the stack.
///
/// Before 1.5 such a run was exported to a file of its own and that file was inserted
/// as one clip. This draws the same frames without the extra encode: the canvas, the
/// black behind each clip, and the transitions' arithmetic are the pre-render's.
struct TransitionGroup: Sendable {
    /// A clip, by the composition track it's on and the time it plays.
    struct Piece: Sendable {
        let trackID: CMPersistentTrackID
        let range: CMTimeRange
    }

    enum Kind: Sendable {
        case dissolve
        case fade
        /// The outgoing clip moves by `offset`, in top-left-origin points, and the
        /// incoming one arrives from `-offset`.
        case slide(offset: CGPoint)
        case effect(any TransitionEffect)
    }

    /// A transition between two clips, over the time it's drawn.
    struct Join: Sendable {
        let range: CMTimeRange
        let outgoing: CMPersistentTrackID
        let incoming: CMPersistentTrackID
        let kind: Kind
    }

    /// The two composition tracks, in stacking order.
    let trackIDs: [CMPersistentTrackID]
    let pieces: [Piece]
    let joins: [Join]
    /// The frame the clips are placed on: the preset's resolution.
    let canvasSize: CGSize
    /// Where the video's crop starts on the canvas, from the top left.
    let cropOffset: CGPoint
    /// A Track's effects, on the video's frame: the canvas, less what's cropped off.
    var effects: GroupEffects?
    /// A Track's opacity.
    var opacity: Double = 1
    /// The region a Track is placed in, on the canvas from the top left: the group
    /// draws inside it, over black, and leaves the rest of the frame clear. Added in 1.6.
    var region: CGRect?

    /// From the first clip's start to the last one's end.
    var range: CMTimeRange {
        CMTimeRange(start: pieces.first?.range.start ?? .zero, end: pieces.last?.range.end ?? .zero)
    }

    /// The tracks with a clip playing at `time`.
    func tracks(at time: CMTime) -> [CMPersistentTrackID] {
        pieces.filter { $0.range.containsTime(time) }.map(\.trackID)
    }

    /// The group at `time` on a `renderSize` frame, from `placed`: each playing clip's
    /// frame placed on the canvas. `nil` outside the group, so lower layers show.
    /// For a `transparent` video the group draws over clear instead of black.
    func draw(_ placed: [CMPersistentTrackID: CIImage], at time: CMTime, renderSize: CGSize, transparent: Bool = false) -> CIImage? {
        guard range.containsTime(time) else { return nil }
        // Core Image's origin is the bottom left.
        let canvas = region.map {
            CGRect(x: $0.minX, y: canvasSize.height - $0.maxY, width: $0.width, height: $0.height)
        } ?? CGRect(origin: .zero, size: canvasSize)
        // What's left of the canvas by the video's crop, which starts at the top left.
        let visible = CGRect(
            x: cropOffset.x, y: canvasSize.height - cropOffset.y - renderSize.height,
            width: renderSize.width, height: renderSize.height
        )
        let black = CIImage(color: transparent ? .clear : .black).cropped(to: canvas)
        func backed(_ trackID: CMPersistentTrackID) -> CIImage {
            placed[trackID].map { $0.composited(over: black) } ?? black
        }

        var frame: CIImage
        if let join = joins.first(where: { $0.range.containsTime(time) }) {
            frame = join.draw(from: backed(join.outgoing), to: backed(join.incoming), at: time, over: black,
                              in: region == nil ? visible : canvas)
        } else if let piece = pieces.last(where: { $0.range.containsTime(time) }) {
            frame = backed(piece.trackID)
        } else {
            frame = black
        }
        // The pre-render was an opaque file, so what the effects leave clear is black.
        if let effects {
            frame = effects.apply(to: frame.moved(-visible.minX, -visible.minY), at: time, renderSize: renderSize)
                .moved(visible.minX, visible.minY)
                .composited(over: black)
        }
        if region != nil {
            frame = frame.cropped(to: canvas)
        }
        if opacity < 1 {
            frame = Self.faded(frame, Float(opacity))
        }
        return frame.moved(-visible.minX, -visible.minY).cropped(to: CGRect(origin: .zero, size: renderSize))
    }

    /// `image` with its alpha scaled by `opacity`, as a layer instruction's opacity does.
    static func faded(_ image: CIImage, _ opacity: Float) -> CIImage {
        guard opacity < 1 else { return image }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(opacity, 0))),
        ])
    }
}

extension TransitionGroup.Join {
    /// The transition at `time`, from the two clips' frames, each already over black.
    /// The built-in ones draw what AVFoundation's compositor drew from the transitions
    /// route's layer instructions. A custom one gets the part of them in `area`, the frame
    /// it's for, with its origin at zero.
    func draw(from outgoing: CIImage, to incoming: CIImage, at time: CMTime, over black: CIImage, in area: CGRect) -> CIImage {
        let canvas = black.extent
        let elapsed = CMTimeSubtract(time, range.start)
        let progress = min(1, max(0, elapsed.seconds / range.duration.seconds))
        switch kind {
        case .dissolve:
            // A linear mix of the two. Before 1.6 both were faded and stacked, and the
            // frame dipped to three quarters of its brightness halfway through.
            return outgoing
                .applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: incoming, kCIInputTimeKey: progress,
                ])
                .cropped(to: canvas)
                .composited(over: black)
        case .fade:
            // Through black: the outgoing clip fades out over the first half, the
            // incoming one in over the second.
            let half = CMTimeMultiplyByRatio(range.duration, multiplier: 1, divisor: 2)
            let middle = CMTimeAdd(range.start, half)
            if CMTimeCompare(time, middle) < 0 {
                let fraction = elapsed.seconds / half.seconds
                return TransitionGroup.faded(outgoing, Float(1 - fraction)).composited(over: black)
            }
            let fraction = CMTimeSubtract(time, middle).seconds / half.seconds
            return TransitionGroup.faded(incoming, Float(min(1, fraction))).composited(over: black)
        case .slide(let offset):
            // `offset` is top-down; Core Image's y axis points up.
            let p = CGFloat(progress)
            let out = outgoing.transformed(by: CGAffineTransform(translationX: offset.x * p, y: -offset.y * p))
            let into = incoming.transformed(by: CGAffineTransform(translationX: -offset.x * (1 - p), y: offset.y * (1 - p)))
            let below = into.cropped(to: canvas).composited(over: black)
            return out.cropped(to: canvas).composited(over: below)
        case .effect(let effect):
            let context = EffectContext(
                time: elapsed, compositionTime: time, duration: range.duration, renderSize: area.size
            )
            func inFrame(_ image: CIImage) -> CIImage { image.cropped(to: area).moved(-area.minX, -area.minY) }
            return effect.render(from: inFrame(outgoing), to: inFrame(incoming), progress: progress, context: context)
                .moved(area.minX, area.minY)
                .cropped(to: area)
                .composited(over: black)
        }
    }
}

private extension CIImage {
    func moved(_ x: CGFloat, _ y: CGFloat) -> CIImage {
        x == 0 && y == 0 ? self : transformed(by: CGAffineTransform(translationX: x, y: y))
    }
}
