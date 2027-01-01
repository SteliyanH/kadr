import Foundation
import CoreMedia

/// A parallel sub-timeline anchored at an explicit composition time. Tracks let you
/// group multiple clips that should play together as a unit alongside the main
/// timeline — e.g. a sequence of picture-in-picture clips, or a multi-clip overlay
/// with its own internal transitions.
///
/// ```swift
/// Video {
///     VideoClip(url: main).trimmed(to: 0...20)            // main timeline
///
///     Track(at: 2.0) {                                     // PiP track from t=2s
///         VideoClip(url: pipA).trimmed(to: 0...3)
///         Transition.dissolve(duration: 0.5)
///         VideoClip(url: pipB).trimmed(to: 0...3)
///     }
/// }
/// ```
///
/// **Always parallel.** A `Track` always has a `startTime` (defaults to `.zero` if you
/// use the parameter-less init); it does not participate in the implicit linear chain.
/// Use bare clips at the top level for the main timeline; use `Track {}` (or
/// ``VideoClip/at(time:)-(CMTime)``) for parallel content.
///
/// **Inside a Track, clips chain.** The contents of a `Track {}` block follow the
/// regular implicit-chain semantic in *track-relative* time — the first clip starts at
/// the track's `startTime`, the next picks up where the previous ended, and so on.
/// Transitions and the v0.6 single-track timeline rules apply within the track.
///
/// **Optional name (v0.7).** Pass `name:` to attach a human-readable label that
/// surfaces through ``Video/clips``. Downstream tooling (kadr-ui's `TimelineView`)
/// uses it for lane labels in place of auto-generated "Track 1" / "Track 2" captions.
public struct Track: Clip, Sendable {

    /// The clips belonging to this track, in declaration order. Iterate to inspect the
    /// track's internal sub-timeline.
    public internal(set) var clips: [any Clip]

    /// Composition time at which this track starts. Always non-`nil` for `Track`
    /// (defaults to `.zero` from the parameter-less init); the protocol type is
    /// `CMTime?` because the broader ``Clip/startTime`` requirement allows `nil`
    /// (`Transition` and unanchored regular clips).
    public internal(set) var startTime: CMTime?

    /// Optional human-readable label for the track. Surfaced through ``Video/clips``
    /// for downstream tooling — kadr-ui's `TimelineView` uses it for lane labels in
    /// place of auto-generated "Track 1" / "Track 2" captions. `nil` by default.
    /// Added in v0.7.
    public internal(set) var name: String?

    /// Multiplier applied to every inner clip's opacity at render time. `1.0`
    /// (default) is fully opaque. Set via ``opacity(_:)``. Inner clip's own opacity
    /// (set via per-clip `.opacity(_:)`) is multiplied by this factor — a clip at
    /// `.opacity(0.8)` inside a track at `.opacity(0.5)` renders at effective
    /// opacity `0.4`. Added in v0.10.
    public internal(set) var opacityFactor: Double

    /// Effects applied to the Track's clips composited together, on the video's
    /// frame, in the order they were added. Set via ``effect(_:)``. Added in 1.5.
    public internal(set) var effects: [any VideoEffect]

    /// How the Track's clips mix with the layers below the Track, or `nil` to draw
    /// them over. A clip inside with its own ``Clip/blendMode`` keeps it. Set via
    /// ``blendMode(_:)``. Added in 1.6.
    public internal(set) var blendMode: BlendMode?

    /// The part of the frame the Track's clips are placed in, or `nil` for the whole
    /// frame. A clip inside with its own ``Clip/region`` keeps it. Set via
    /// ``placed(in:)``. Added in 1.6.
    public internal(set) var region: Region?

    /// What's drawn around the Track's clips when they're fitted into their frame, or
    /// `nil` to fill it. A clip inside with its own ``Clip/fitBackground`` keeps it.
    /// Set via ``fit(background:)``. Added in 1.6.
    public internal(set) var fitBackground: FitBackground?

    /// Build a track that starts at composition time `.zero` (composition's t=0).
    public init(name: String? = nil, @VideoBuilder _ content: () -> [any Clip]) {
        self.clips = content()
        self.startTime = .zero
        self.name = name
        self.opacityFactor = 1.0
        self.effects = []
        self.blendMode = nil
        self.region = nil
        self.fitBackground = nil
    }

    /// Build a track anchored at a `CMTime` start position.
    public init(at time: CMTime, name: String? = nil, @VideoBuilder _ content: () -> [any Clip]) {
        self.clips = content()
        self.startTime = time
        self.name = name
        self.opacityFactor = 1.0
        self.effects = []
        self.blendMode = nil
        self.region = nil
        self.fitBackground = nil
    }

    /// Build a track anchored at a `TimeInterval` start position. Convenience overload.
    public init(at time: TimeInterval, name: String? = nil, @VideoBuilder _ content: () -> [any Clip]) {
        self.init(at: CMTime(seconds: time, preferredTimescale: 600), name: name, content)
    }

    /// A copy with `mutate` applied, for the modifiers.
    internal func with(_ mutate: (inout Track) -> Void) -> Track {
        var copy = self
        mutate(&copy)
        return copy
    }

    /// Adds a ``VideoEffect`` to the Track. It draws on the Track's clips composited
    /// together, on the video's frame, as they play. Added in 1.5.
    public func effect(_ effect: any VideoEffect) -> Track {
        with { $0.effects.append(effect) }
    }

    /// Apply a per-track opacity factor in `0...1`. Multiplies every inner clip's
    /// effective opacity at render time. `1.0` (default) is fully opaque; `0.5`
    /// fades the entire track to half opacity. Useful for fading B-roll over A-roll
    /// without per-clip wiring. A Track's ``effects`` draw first, and what they draw fades.
    ///
    /// ```swift
    /// Track {
    ///     VideoClip(url: bRollA).trimmed(to: 0...3)
    ///     VideoClip(url: bRollB).trimmed(to: 0...4)
    /// }
    /// .opacity(0.6)
    /// .at(time: 2.0)
    /// ```
    ///
    /// Composes with per-clip `.opacity(_:)`: a clip at `.opacity(0.8)` inside this
    /// track at `.opacity(0.5)` renders at effective opacity `0.4`. Added in v0.10.
    public func opacity(_ factor: Double) -> Track {
        with { $0.opacityFactor = factor }
    }

    /// Mixes the Track's clips with the layers below it instead of drawing them over.
    ///
    /// ```swift
    /// Track(at: 0) {
    ///     VideoClip(url: dustA).trimmed(to: 0...4)
    ///     VideoClip(url: dustB).trimmed(to: 0...4)
    /// }
    /// .blendMode(.screen)
    /// ```
    ///
    /// The mode applies to each clip inside that has none of its own. See
    /// ``BlendMode``. Added in 1.6.
    public func blendMode(_ mode: BlendMode?) -> Track {
        with { $0.blendMode = mode }
    }

    /// Places the Track's clips in `region`, a part of the frame, instead of the whole
    /// of it.
    ///
    /// ```swift
    /// Track(at: 0) {
    ///     VideoClip(url: guestA).trimmed(to: 0...4)
    ///     VideoClip(url: guestB).trimmed(to: 0...4)
    /// }
    /// .placed(in: .rightHalf)
    /// ```
    ///
    /// Each clip inside that has no region of its own fills the region and is cut off
    /// at its edges. See ``Region``. Added in 1.6.
    public func placed(in region: Region?) -> Track {
        with { $0.region = region }
    }

    /// Fits each clip inside that doesn't say otherwise into its frame instead of
    /// filling it, with `background` in the bars. See ``FitBackground``. Added in 1.6.
    public func fit(background: FitBackground = .clear) -> Track {
        with { $0.fitBackground = background }
    }

    /// How long the track plays, in track-relative time: its clips one after
    /// another, less the overlap of each dissolve and slide, as ``Video/duration``
    /// counts them. For untrimmed `VideoClip`s the contribution is `.zero`
    /// synchronously — load ``VideoClip/metadata`` to read the asset's true duration.
    public var duration: CMTime {
        Transition.timelineDuration(of: clips)
    }

    /// Tracks themselves don't carry a ``ClipID``. The clips *inside* a track are
    /// individually addressable via their own `.id(_:)` modifiers.
    public var clipID: ClipID? { nil }
}
