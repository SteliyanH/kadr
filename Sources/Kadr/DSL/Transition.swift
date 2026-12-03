import Foundation
import CoreMedia

/// Direction the **incoming** clip slides in from during a ``Transition`` `.slide`.
/// The outgoing clip slides off in the opposite direction.
public enum SlideDirection: Sendable {
    case fromLeft, fromRight, fromTop, fromBottom
}

/// A timed transition between two media clips.
///
/// Transition durations are stored as `CMTime` for frame-accurate precision.
/// `TimeInterval`-based factory overloads are provided for ergonomic call sites:
///
///     Transition.fade(duration: 0.5)                              // TimeInterval factory
///     Transition.fade(duration: CMTime(value: 1, timescale: 30))  // exact: 1 frame at 30fps
public enum Transition: Clip, Sendable {
    case fade(duration: CMTime)
    case slide(direction: SlideDirection, duration: CMTime)
    case dissolve(duration: CMTime)

    public var duration: CMTime {
        switch self {
        case .fade(let d): return d
        case .slide(_, let d): return d
        case .dissolve(let d): return d
        }
    }
}

extension Transition {
    /// How much the transition shortens the timeline: the clip after it starts this
    /// much before the clip before it ends. A dissolve and a slide overlap their
    /// clips by their whole duration; a fade goes to black and back without
    /// overlapping, so it shortens nothing.
    var timelineOverlap: CMTime {
        switch self {
        case .dissolve(let d): return d
        case .fade: return .zero
        case .slide(_, let d): return d
        }
    }

    /// The length of a run of clips laid out the way the engine places them:
    /// chained clips one after another, less each transition's overlap, and clips
    /// with a start time (`.at(time:)`, `Track`) on layers of their own. The
    /// composition lasts until whichever ends last.
    static func timelineDuration(of clips: [any Clip]) -> CMTime {
        var chain = CMTime.zero
        var end = CMTime.zero
        for clip in clips {
            if let transition = clip as? any TransitionClip {
                chain = CMTimeSubtract(chain, transition.timelineOverlap)
            } else if let start = clip.startTime {
                end = CMTimeMaximum(end, CMTimeAdd(start, clip.duration))
            } else {
                chain = CMTimeAdd(chain, clip.duration)
            }
        }
        return CMTimeMaximum(CMTimeMaximum(chain, end), .zero)
    }

    /// Fade-through-black transition. `TimeInterval` convenience overload.
    public static func fade(duration: TimeInterval) -> Transition {
        .fade(duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    /// Slide transition. `TimeInterval` convenience overload.
    public static func slide(direction: SlideDirection, duration: TimeInterval) -> Transition {
        .slide(direction: direction, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    /// Cross-dissolve transition. `TimeInterval` convenience overload.
    public static func dissolve(duration: TimeInterval) -> Transition {
        .dissolve(duration: CMTime(seconds: duration, preferredTimescale: 600))
    }
}
