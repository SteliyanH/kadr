import Foundation
import CoreMedia

/// A slow push, pull or drift across a still image: the Ken Burns effect.
///
/// A move is a pair of ``Transform``s, one for the first frame and one for the last.
/// ``ImageClip/kenBurns(_:timing:)`` animates between them over the clip's duration.
///
/// ```swift
/// ImageClip(photo, duration: 4).kenBurns()                     // push in 12%
/// ImageClip(photo, duration: 4).kenBurns(.zoomOut(by: 0.08))   // pull back
/// ImageClip(photo, duration: 4).kenBurns(.drift(.left))        // slide across
/// ```
///
/// Keep the amount small. Around 10% over a few seconds reads as intent; much more
/// reads as a zoom, and on a still it mostly shows compression artefacts.
public struct KenBurns: Sendable, Equatable {

    /// The transform at the clip's first frame.
    public var from: Transform

    /// The transform at the clip's last frame.
    public var to: Transform

    /// A move between two transforms of your own.
    public init(from: Transform, to: Transform) {
        self.from = from
        self.to = to
    }

    /// Push in: scale from `1` to `1 + amount` around the centre.
    public static func zoomIn(by amount: Double = 0.12) -> KenBurns {
        KenBurns(from: Transform(scale: 1), to: Transform(scale: 1 + max(0, amount)))
    }

    /// Pull back: scale from `1 + amount` to `1` around the centre.
    public static func zoomOut(by amount: Double = 0.12) -> KenBurns {
        KenBurns(from: Transform(scale: 1 + max(0, amount)), to: Transform(scale: 1))
    }

    /// Drift across the image at a steady `1 + amount` scale.
    ///
    /// The picture moves in `direction`: `.left` slides it leftwards, revealing more
    /// of its right side. The image travels the margin the scale gives it, so a frame
    /// the image fills stays filled.
    public static func drift(_ direction: Direction, by amount: Double = 0.12) -> KenBurns {
        let amount = max(0, amount)
        let shift = amount / 2
        let (dx, dy): (Double, Double)
        switch direction {
        case .left: (dx, dy) = (-shift, 0)
        case .right: (dx, dy) = (shift, 0)
        case .up: (dx, dy) = (0, -shift)
        case .down: (dx, dy) = (0, shift)
        }
        return KenBurns(
            from: Transform(center: .normalized(x: 0.5 - dx, y: 0.5 - dy), scale: 1 + amount),
            to: Transform(center: .normalized(x: 0.5 + dx, y: 0.5 + dy), scale: 1 + amount)
        )
    }

    /// The direction a ``drift(_:by:)`` moves the picture.
    public enum Direction: Sendable, Equatable, CaseIterable {
        case left, right, up, down
    }

    /// The move as a keyframe animation lasting `duration`.
    func animation(over duration: CMTime, timing: TimingFunction) -> Animation<Transform> {
        .keyframes([
            .at(CMTime.zero, value: from),
            .at(duration, value: to),
        ], timing: timing)
    }
}

extension ImageClip {

    /// Moves the image slowly across the clip's duration: the Ken Burns effect.
    ///
    /// ```swift
    /// ImageClip(photo, duration: 4).kenBurns()
    /// ImageClip(photo, duration: 4).kenBurns(.drift(.right), timing: .linear)
    /// ```
    ///
    /// This sets the clip's transform animation, replacing one set earlier with
    /// ``transform(_:animation:)``. The move is timed to the duration the clip has
    /// now, so change the duration before calling it, not after.
    ///
    /// - Parameters:
    ///   - move: The move to make. The default pushes in 12%.
    ///   - timing: How the move eases. The default starts and ends gently.
    public func kenBurns(_ move: KenBurns = .zoomIn(), timing: TimingFunction = .easeInOut) -> ImageClip {
        transform(move.from, animation: move.animation(over: duration, timing: timing))
    }
}
