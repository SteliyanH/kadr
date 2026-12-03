import CoreImage
import CoreMedia
import Foundation

/// Code that draws a transition: the outgoing clip's frame and the incoming one's,
/// combined as the transition progresses.
///
/// ```swift
/// struct Wipe: TransitionEffect {
///     func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage {
///         let edge = context.renderSize.width * progress
///         return incoming.cropped(to: CGRect(x: 0, y: 0, width: edge, height: context.renderSize.height))
///             .composited(over: outgoing)
///     }
/// }
///
/// Video {
///     VideoClip(url: a)
///     EffectTransition(Wipe(), duration: 0.5)
///     VideoClip(url: b)
/// }
/// ```
///
/// Use it through ``EffectTransition``. Added in 1.5.
public protocol TransitionEffect: Sendable {
    /// The frame `progress` of the way through the transition, from 0 (all outgoing)
    /// to 1 (all incoming), linearly. Both images are placed on the video's frame.
    /// `context.time` counts from the transition's start, and `context.duration` is
    /// its length.
    func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage
}

/// A transition drawn by a ``TransitionEffect``. It sits between two clips and overlaps
/// them by its duration, as a dissolve does: never first or last, never two in a row,
/// and shorter than the clips beside it. Added in 1.5.
public struct EffectTransition: Clip, Sendable {
    public let effect: any TransitionEffect
    /// How long the transition lasts. The video is shorter by this much, as with a dissolve.
    public let duration: CMTime

    public init(_ effect: any TransitionEffect, duration: CMTime) {
        self.effect = effect
        self.duration = duration
    }

    public init(_ effect: any TransitionEffect, duration: TimeInterval) {
        self.init(effect, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }
}

/// A clip that joins the clips beside it: the built-in ``Transition`` or an
/// ``EffectTransition``. The placement rules and timing are the same for both.
protocol TransitionClip: Clip {
    /// How much the clips on either side overlap.
    var timelineOverlap: CMTime { get }
    /// How long the transition takes of the outgoing clip's end, and of the incoming
    /// clip's start.
    var sideLength: CMTime { get }
}

extension Transition: TransitionClip {
    var sideLength: CMTime {
        switch self {
        case .dissolve(let d): return d
        case .fade(let d): return CMTimeMultiplyByRatio(d, multiplier: 1, divisor: 2)
        case .slide(_, let d): return d
        }
    }
}

extension EffectTransition: TransitionClip {
    var timelineOverlap: CMTime { duration }
    var sideLength: CMTime { duration }
}

/// An ``EffectTransition`` in a composition: the time it takes and the composition
/// tracks of the clips it joins.
struct CustomTransitionWork: Sendable {
    let range: CMTimeRange
    let outgoing: CMPersistentTrackID
    let incoming: CMPersistentTrackID
    let effect: any TransitionEffect

    /// `images`, drawn from `trackIDs`, with the two the transition joins replaced by
    /// what it draws, at the outgoing image's place.
    func draw(_ images: [CIImage], trackIDs: [CMPersistentTrackID], at time: CMTime, renderSize: CGSize) -> [CIImage] {
        let frame = CGRect(origin: .zero, size: renderSize)
        let blank = CIImage(color: .clear).cropped(to: frame)
        let outgoingIndex = trackIDs.firstIndex(of: outgoing)
        let incomingIndex = trackIDs.firstIndex(of: incoming)
        let progress = min(1, max(0, CMTimeSubtract(time, range.start).seconds / range.duration.seconds))
        let context = EffectContext(
            time: CMTimeSubtract(time, range.start), compositionTime: time,
            duration: range.duration, renderSize: renderSize
        )
        let drawn = effect.render(
            from: outgoingIndex.map { images[$0] } ?? blank,
            to: incomingIndex.map { images[$0] } ?? blank,
            progress: progress, context: context
        ).cropped(to: frame)

        var result: [CIImage] = []
        for (index, image) in images.enumerated() {
            if index == incomingIndex { continue }
            result.append(index == outgoingIndex ? drawn : image)
        }
        if outgoingIndex == nil { result.insert(drawn, at: 0) }
        return result
    }
}
