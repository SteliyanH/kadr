import Foundation
import CoreMedia

/// A frame held still partway through a ``VideoClip``. Added with
/// ``VideoClip/freeze(at:for:)-(CMTime,CMTime)``.
public struct FreezeFrame: Sendable, Equatable {

    /// When the frame is held, measured into the clip as it plays: after its trim and
    /// speed, not counting other freeze frames.
    public let time: CMTime

    /// How long the frame is held.
    public let duration: CMTime

    public init(time: CMTime, duration: CMTime) {
        self.time = time
        self.duration = duration
    }
}

extension VideoClip {

    /// Holds the frame at `time` still for `duration`, then plays on.
    ///
    /// ```swift
    /// VideoClip(url: jump)
    ///     .trimmed(to: 0...6)
    ///     .freeze(at: 3.2, for: 1.5)    // hold the peak of the jump
    /// ```
    ///
    /// The clip gets longer by `duration`, and its audio is silent while the frame is
    /// held. `time` counts the clip as it plays, after its trim and speed, so a freeze
    /// at 2 seconds on a half-speed clip holds what shows 2 seconds in. Several freezes
    /// on one clip don't move each other: each `time` ignores the others.
    ///
    /// A `time` at or past the clip's end holds its last frame, the usual way to end
    /// on a still. A `duration` of zero or less adds nothing.
    public func freeze(at time: CMTime, for duration: CMTime) -> VideoClip {
        guard duration.isNumeric, duration > .zero, time.isNumeric else { return self }
        return with {
            $0.freezeFrames.append(FreezeFrame(time: CMTimeMaximum(time, .zero), duration: duration))
        }
    }

    /// Holds the frame at `time` seconds still for `duration` seconds, then plays on.
    /// See ``freeze(at:for:)-(CMTime,CMTime)``.
    public func freeze(at time: TimeInterval, for duration: TimeInterval) -> VideoClip {
        freeze(
            at: CMTime(seconds: time, preferredTimescale: 600),
            for: CMTime(seconds: duration, preferredTimescale: 600)
        )
    }

    /// Replaces the clip's freeze frames with `frames`; `[]` removes them all.
    ///
    /// For code that stores a clip and rebuilds it. Frames with a duration of zero or
    /// less are dropped, as ``freeze(at:for:)-(CMTime,CMTime)`` drops them.
    public func freezeFrames(_ frames: [FreezeFrame]) -> VideoClip {
        frames.reduce(with { $0.freezeFrames = [] }) { $0.freeze(at: $1.time, for: $1.duration) }
    }
}
