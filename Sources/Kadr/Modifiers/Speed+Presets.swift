import Foundation
import CoreMedia

/// Ready-made speed ramps, named after the presets in phone editors.
///
/// Each one is an ordinary ``Speed/curved(_:)`` curve, so it goes through
/// ``VideoClip/speed(_:)`` like any other:
///
/// ```swift
/// VideoClip(url: jump)
///     .trimmed(to: 0...6)
///     .speed(.hero(at: 3.0))      // slow motion around the landing
/// ```
///
/// **Times are in the clip's source.** Like every speed curve, a preset is measured
/// in seconds from the start of the trimmed source, before the ramp changes how long
/// anything lasts. `.hero(at: 3.0)` on a clip trimmed to `10...16` slows down 13
/// seconds into the file, which is 3 seconds into the clip.
///
/// Outside its keyframes a curve holds its nearest value, so a preset that ends at
/// normal speed plays the rest of the clip at normal speed.
extension Speed {

    /// Normal speed, slowing into a held slow-motion moment, then back to normal.
    ///
    /// ```swift
    /// clip.speed(.hero(at: 2.5))              // 0.25× for half a second at 2.5 s
    /// clip.speed(.hero(at: 2.5, hold: 1.0))   // a longer slow-motion moment
    /// ```
    ///
    /// - Parameters:
    ///   - moment: Seconds into the source where the slow motion is centred.
    ///   - slowdown: The speed at the moment. `0.25` is the slowest kadr plays.
    ///   - hold: Seconds of source held at `slowdown`.
    ///   - ramp: Seconds of source spent easing into and out of the slow motion.
    public static func hero(
        at moment: TimeInterval,
        slowdown: Double = 0.25,
        hold: TimeInterval = 0.5,
        ramp: TimeInterval = 0.3
    ) -> Speed {
        dip(at: moment, around: 1.0, to: slowdown, hold: hold, ramp: ramp)
    }

    /// Fast, then a sharp drop into slow motion, then fast again: the "bullet time"
    /// ramp.
    ///
    /// ```swift
    /// clip.speed(.bullet(at: 1.8))
    /// ```
    ///
    /// - Parameters:
    ///   - moment: Seconds into the source where the slow motion is centred.
    ///   - fast: The speed before and after the moment.
    ///   - slowdown: The speed at the moment.
    ///   - hold: Seconds of source held at `slowdown`.
    ///   - ramp: Seconds of source spent changing between `fast` and `slowdown`.
    public static func bullet(
        at moment: TimeInterval,
        fast: Double = 2.0,
        slowdown: Double = 0.25,
        hold: TimeInterval = 0.6,
        ramp: TimeInterval = 0.2
    ) -> Speed {
        dip(at: moment, around: fast, to: slowdown, hold: hold, ramp: ramp)
    }

    /// Alternating fast and slow stretches across the clip, for cutting to a beat.
    ///
    /// ```swift
    /// clip.trimmed(to: 0...8).speed(.montage(over: 8, beats: 4))
    /// ```
    ///
    /// The source is split into `beats` equal stretches that alternate between
    /// `fast` and `slow`, starting fast, with a short ease between them.
    ///
    /// - Parameters:
    ///   - duration: Seconds of source the pattern covers, usually the clip's trimmed
    ///     length.
    ///   - beats: How many stretches to alternate across. At least 1.
    ///   - fast: The speed of the odd stretches.
    ///   - slow: The speed of the even stretches.
    public static func montage(
        over duration: TimeInterval,
        beats: Int = 4,
        fast: Double = 2.0,
        slow: Double = 0.5
    ) -> Speed {
        let count = max(1, beats)
        let length = max(0, duration) / Double(count)
        let ease = length * 0.15
        var keyframes: [Animation<Double>.Keyframe] = []
        for beat in 0..<count {
            let value = beat.isMultiple(of: 2) ? fast : slow
            let start = Double(beat) * length
            keyframes.append(.at(start + ease, value: value))
            keyframes.append(.at(start + length - ease, value: value))
        }
        return .curved(.keyframes(keyframes, timing: .easeInOut))
    }

    /// Starts fast and settles to normal speed: a quick entrance.
    ///
    /// ```swift
    /// clip.speed(.flashIn())
    /// ```
    ///
    /// - Parameters:
    ///   - duration: Seconds of source spent slowing from `fast` to normal.
    ///   - fast: The speed at the first frame. `4.0` is the fastest kadr plays.
    public static func flashIn(over duration: TimeInterval = 1.0, fast: Double = 4.0) -> Speed {
        .curved(.keyframes([
            .at(0, value: fast),
            .at(max(0, duration), value: 1.0),
        ], timing: .easeOut))
    }

    /// Plays at normal speed and speeds up at the end: a quick exit.
    ///
    /// ```swift
    /// clip.trimmed(to: 0...5).speed(.flashOut(from: 4.0))
    /// ```
    ///
    /// - Parameters:
    ///   - start: Seconds into the source where the speed-up begins.
    ///   - duration: Seconds of source spent speeding up from normal to `fast`.
    ///   - fast: The speed reached at the end of the ramp, held after it.
    public static func flashOut(
        from start: TimeInterval,
        over duration: TimeInterval = 1.0,
        fast: Double = 4.0
    ) -> Speed {
        let from = max(0, start)
        return .curved(.keyframes([
            .at(from, value: 1.0),
            .at(from + max(0, duration), value: fast),
        ], timing: .easeIn))
    }

    /// `around` → ramp → `to`, held, → ramp → `around`, centred on `moment`.
    private static func dip(
        at moment: TimeInterval,
        around base: Double,
        to slowdown: Double,
        hold: TimeInterval,
        ramp: TimeInterval
    ) -> Speed {
        let halfHold = max(0, hold) / 2
        let ramp = max(0, ramp)
        let holdStart = max(0, moment - halfHold)
        let holdEnd = max(holdStart, moment + halfHold)
        return .curved(.keyframes([
            .at(max(0, holdStart - ramp), value: base),
            .at(holdStart, value: slowdown),
            .at(holdEnd, value: slowdown),
            .at(holdEnd + ramp, value: base),
        ], timing: .easeInOut))
    }
}
