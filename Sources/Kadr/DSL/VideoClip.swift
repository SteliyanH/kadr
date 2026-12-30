import Foundation
import CoreMedia
import CoreImage
import AVFoundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Asset-level information about a `VideoClip`'s source file. Read via
/// ``VideoClip/metadata``.
public struct VideoClipMetadata: Sendable {
    /// Total duration of the source asset (before any trim or speed adjustment).
    public let duration: CMTime
    /// Size of the source video track as stored, in pixels.
    ///
    /// Cameras store a portrait recording as landscape pixels and a rotation, so a
    /// portrait iPhone clip reports `1920×1080` here. For the size it appears on
    /// screen, use ``displaySize``.
    public let resolution: CGSize
    /// Size of the source video as it appears on screen, in pixels: ``resolution``
    /// with the track's rotation applied, so a portrait iPhone clip reports
    /// `1080×1920`. This is the size kadr fits into the export frame.
    public let displaySize: CGSize
    /// Nominal frame rate reported by the source video track, in frames per second.
    public let frameRate: Double
    /// `true` if the source asset contains at least one audio track.
    public let hasAudio: Bool
}

/// A clip backed by a video file at a `URL`. Apply modifiers to trim, reverse, mute,
/// replace audio, or change playback speed.
///
/// ```swift
/// VideoClip(url: clipURL)
///     .trimmed(to: 0...10)
///     .speed(.flat(0.5))     // half-speed slow-mo
///     .muted()
/// ```
///
/// Time-related modifiers like ``trimmed(to:)-(CMTimeRange)`` and ``thumbnail(at:)-(CMTime)``
/// accept both `CMTime` (frame-accurate) and `TimeInterval` (ergonomic) forms.
public struct VideoClip: Clip, Sendable {
    /// File URL of the source video.
    public internal(set) var url: URL

    /// The active trim range in source-asset time, or `nil` if the full asset is used.
    /// Set via ``trimmed(to:)-(CMTimeRange)`` (CMTimeRange or ClosedRange<TimeInterval>).
    public internal(set) var trimRange: CMTimeRange?

    /// `true` if the clip is played in reverse. Set via ``reversed()``.
    public internal(set) var isReversed: Bool

    /// `true` if the source asset's audio is dropped from the timeline. Set via ``muted()``.
    public internal(set) var isMuted: Bool

    /// Playback volume for this clip's audio. `1.0` (the default) is the source's own
    /// level, `0.5` is half, `0.0` is silence. Set via ``volume(_:)``.
    ///
    /// Independent of ``isMuted``: muting drops the audio track from the composition
    /// entirely, while a volume of `0` keeps it and plays it silently. Prefer
    /// ``muted()`` when the audio is not wanted at all — it is cheaper, because there
    /// is no track to mix.
    ///
    /// Added in v0.18.
    public internal(set) var volumeLevel: Double

    /// External audio file replacing the source asset's audio, or `nil`. Set via ``withAudio(_:)``.
    public internal(set) var replacementAudioURL: URL?

    /// Playback speed multiplier in `0.25...4.0`; `1.0` is real-time. Set via ``speed(_:)``.
    public internal(set) var speedRate: Double

    /// Optional non-linear speed curve over clip-relative time. When set, takes precedence
    /// over ``speedRate`` — values in the animation are speed multipliers (1.0 = normal,
    /// 0.5 = half-speed, 2.0 = 2×). The engine integrates the curve into a piecewise-linear
    /// time map and applies via repeated `scaleTimeRange` segments. Composes with
    /// ``trimmed(to:)-(CMTimeRange)``: trim is applied first (selects the source range), then the speed
    /// curve maps that range to the timeline. Set via ``speed(_:)`` with ``Speed/curved(_:)``. Added in v0.9.
    public internal(set) var speedCurve: Animation<Double>?

    /// Filters applied to this clip in declaration order. Set via ``filter(_:)``.
    public internal(set) var filters: [Filter]

    /// Stable identifiers for each ``Filter`` slot, parallel to ``filters``.
    /// `filterIDs[i]` is the identity of `filters[i]`. Auto-generated on
    /// every ``filter(_:)`` call; preserved across modifier rebuilds.
    ///
    /// Use the keyed surface (``filterAnimation(for:)``,
    /// ``setFilter(for:_:)``, ``removeFilter(for:)``) to mutate filters and
    /// their animations without the parallel-index drift the v0.10.x API
    /// was exposed to. Added in v0.11.
    public internal(set) var filterIDs: [FilterID]

    /// Optional clip-relative keyframe animations driving the primary scalar parameter
    /// of each filter. Parallel to ``filters`` — `filterAnimations[i]` (when non-nil)
    /// animates `filters[i]`'s primary scalar (brightness / contrast / saturation /
    /// exposure / sepia intensity). Filters without a primary scalar (.mono, .lut,
    /// .chromaKey) ignore the animation. Set via ``filter(_:animation:)``. Added in
    /// v0.8.2.
    ///
    /// **Index-based access is discouraged as of v0.11.** Prefer
    /// ``filterAnimation(for:)`` keyed by ``FilterID``, which preserves the
    /// animation across filter rebuilds. The index-based surface stays for
    /// back-compat.
    public internal(set) var filterAnimations: [Animation<Double>?]

    /// User-supplied compositors applied to this clip in declaration order, after
    /// ``filters``. Set via ``compositor(_:)-(Compositor)`` or ``compositor(_:)-((CIImage,CompositorContext)->CIImage)``.
    public internal(set) var compositors: [any Compositor]

    /// Effects applied to this clip in the order they were added, after ``filters``
    /// and ``compositors``. Set via ``effect(_:)``, ``crop(at:size:anchor:)`` and
    /// ``mask(_:)-(CIImage)``. Added in 1.5.
    public internal(set) var effects: [any VideoEffect]

    /// Stable identifier for addressing this clip across reorders or trims, set via
    /// ``id(_:)``. `nil` if no ID has been assigned.
    public internal(set) var clipID: ClipID?

    /// Explicit composition start time for this clip, set via ``at(time:)-(CMTime)`` /
    /// ``at(time:)-(TimeInterval)``. `nil` (default) participates in the implicit chain.
    /// See ``Clip/startTime`` for the v0.6 surface contract.
    public internal(set) var startTime: CMTime?

    /// Optional per-clip affine transform applied in the engine's render space. `nil`
    /// (default) leaves the clip's natural aspect-fill layout unchanged. Set via
    /// ``transform(_:)``. Added in v0.8.
    public internal(set) var transform: Transform?

    /// Optional keyframe animation driving ``transform`` over the clip's lifetime. When
    /// set, the engine samples this animation per frame and overrides the static
    /// ``transform`` base for any time inside the animation's keyframes. Outside the
    /// animation range, the static base applies. Set via ``transform(_:animation:)``.
    /// Added in v0.8.
    public internal(set) var transformAnimation: Animation<Transform>?

    /// Optional per-clip opacity in `0...1`. `nil` (default) means fully opaque (1.0)
    /// for compatibility with pre-v0.8 compositions. Set via ``opacity(_:)``. Added in v0.8.
    public internal(set) var opacity: Double?

    /// Optional keyframe animation driving ``opacity`` over the clip's lifetime. Set
    /// via ``opacity(_:animation:)``. Added in v0.8.
    public internal(set) var opacityAnimation: Animation<Double>?

    /// Frames held still partway through the clip, in the order they were added. Set
    /// via ``freeze(at:for:)-(CMTime,CMTime)``. Added in 1.6.
    public internal(set) var freezeFrames: [FreezeFrame]

    /// How the clip's colours mix with the layers below it, or `nil` to draw it over
    /// them. Set via ``blendMode(_:)``. Added in 1.6.
    public internal(set) var blendMode: BlendMode?

    /// The part of the frame the clip is placed in, or `nil` for the whole frame. Set
    /// via ``placed(in:)``. Added in 1.6.
    public internal(set) var region: Region?

    /// What's drawn around the clip when it's fitted into its frame, or `nil` to fill
    /// the frame. Set via ``fit(background:)``. Added in 1.6.
    public internal(set) var fitBackground: FitBackground?

    /// Timeline contribution after trim and speed are applied. Returns `CMTime.zero` when
    /// the clip hasn't been trimmed (the source asset's duration isn't known synchronously
    /// — call ``metadata`` for that).
    public var duration: CMTime {
        guard let trimRange else {
            // Synchronous fallback — actual duration requires async asset loading
            return .zero
        }
        return freezeFrames.reduce(playedDuration(of: trimRange)) { CMTimeAdd($0, $1.duration) }
    }

    /// How long `trimRange` plays at the clip's speed, before freeze frames.
    private func playedDuration(of trimRange: CMTimeRange) -> CMTime {
        // Speed curve takes precedence when set: integrate (1 / curve(t)) over the trim range.
        if let speedCurve {
            let outputSeconds = SpeedCurveSampler.integratedDuration(
                curve: speedCurve,
                sourceDuration: trimRange.duration
            )
            return CMTime(seconds: outputSeconds, preferredTimescale: 600)
        }
        // Apply speed: scaled duration = raw / speedRate
        if speedRate == 1.0 {
            return trimRange.duration
        }
        return CMTimeMultiplyByFloat64(trimRange.duration, multiplier: 1.0 / speedRate)
    }

    /// Asynchronously load the source asset's metadata: duration, stored and on-screen
    /// size, nominal frame rate, and whether it has audio. Throws `KadrError.invalidURL`
    /// if the asset has no video track.
    public var metadata: VideoClipMetadata {
        get async throws {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            guard let videoTrack = tracks.first else {
                throw KadrError.invalidURL(url)
            }
            let (size, preferredTransform, frameRate) = try await videoTrack.load(
                .naturalSize, .preferredTransform, .nominalFrameRate
            )
            let orientation = SourceOrientation(preferredTransform: preferredTransform, naturalSize: size)
            return VideoClipMetadata(
                duration: duration,
                resolution: size,
                displaySize: orientation.displaySize,
                frameRate: Double(frameRate),
                hasAudio: !audioTracks.isEmpty
            )
        }
    }

    /// Build a clip from a video file `URL`. Defaults: full duration, original audio,
    /// 1x speed, not reversed, not muted, no filters or compositors, no explicit start time.
    public init(url: URL) {
        self.url = url
        self.trimRange = nil
        self.isReversed = false
        self.isMuted = false
        self.volumeLevel = 1.0
        self.replacementAudioURL = nil
        self.speedRate = 1.0
        self.speedCurve = nil
        self.filters = []
        self.filterIDs = []
        self.filterAnimations = []
        self.compositors = []
        self.effects = []
        self.clipID = nil
        self.startTime = nil
        self.transform = nil
        self.transformAnimation = nil
        self.opacity = nil
        self.opacityAnimation = nil
        self.freezeFrames = []
        self.blendMode = nil
        self.region = nil
        self.fitBackground = nil
    }

    internal init(
        url: URL,
        trimRange: CMTimeRange?,
        isReversed: Bool,
        isMuted: Bool,
        volumeLevel: Double = 1.0,
        replacementAudioURL: URL?,
        speedRate: Double = 1.0,
        filters: [Filter] = [],
        filterIDs: [FilterID] = [],
        filterAnimations: [Animation<Double>?] = [],
        compositors: [any Compositor] = [],
        clipID: ClipID? = nil,
        startTime: CMTime? = nil,
        transform: Transform? = nil,
        transformAnimation: Animation<Transform>? = nil,
        opacity: Double? = nil,
        opacityAnimation: Animation<Double>? = nil,
        speedCurve: Animation<Double>? = nil
    ) {
        self.url = url
        self.trimRange = trimRange
        self.isReversed = isReversed
        self.isMuted = isMuted
        self.volumeLevel = volumeLevel
        self.replacementAudioURL = replacementAudioURL
        self.speedRate = speedRate
        self.speedCurve = speedCurve
        self.filters = filters
        // v0.11: filterIDs parallels filters. If the caller supplies a
        // matching-length array, use it verbatim (preserves identity across
        // modifier rebuilds). Otherwise generate fresh ids — happens when
        // the public .filter(_:) modifier appends without threading the id
        // through, or in tests passing only filters.
        if filterIDs.count == filters.count {
            self.filterIDs = filterIDs
        } else {
            self.filterIDs = filters.map { _ in FilterID.generate() }
        }
        // Always keep filterAnimations parallel to filters (pad with nils if caller
        // passed a shorter array — defensive against modifier-call bugs in tests).
        if filterAnimations.count == filters.count {
            self.filterAnimations = filterAnimations
        } else {
            self.filterAnimations = Array(repeating: nil, count: filters.count)
        }
        self.compositors = compositors
        self.effects = []
        self.clipID = clipID
        self.startTime = startTime
        self.transform = transform
        self.transformAnimation = transformAnimation
        self.opacity = opacity
        self.opacityAnimation = opacityAnimation
        self.freezeFrames = []
        self.blendMode = nil
        self.region = nil
        self.fitBackground = nil
    }

    // MARK: - Copy-with

    /// A copy of this clip with `mutate` applied.
    ///
    /// Every modifier on `VideoClip` is a copy-with-one-change. Each used to spell
    /// that out by re-invoking the 17-argument initialiser positionally, and there
    /// were 22 such call sites across this file and `Modifiers/`. Adding a property
    /// meant editing all 22 — and missing one silently dropped that property's value
    /// on the floor rather than failing to compile, which is the kind of bug that
    /// reaches a release.
    ///
    /// The stored properties are `internal(set)` for this reason alone. They stay
    /// read-only to every caller outside the module.
    func with(_ mutate: (inout VideoClip) -> Void) -> VideoClip {
        var copy = self
        mutate(&copy)
        return copy
    }

    /// Trim with a `CMTimeRange` for frame-accurate precision.
    public func trimmed(to range: CMTimeRange) -> VideoClip {
        with { $0.trimRange = range }
    }

    /// Trim with a `ClosedRange<TimeInterval>`. Convenience overload — converts to `CMTimeRange`
    /// at timescale 600. For frame-accurate trims at a specific frame rate, prefer
    /// `trimmed(to:)` with a `CMTimeRange`.
    public func trimmed(to range: ClosedRange<TimeInterval>) -> VideoClip {
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 600)
        let end = CMTime(seconds: range.upperBound, preferredTimescale: 600)
        return trimmed(to: CMTimeRange(start: start, duration: CMTimeSubtract(end, start)))
    }

    /// Play this clip, or the part of it that's ``trimmed(to:)-(CMTimeRange)``, backwards.
    /// That part is written backwards to a temporary file before composition, so a long
    /// one takes a while.
    public func reversed() -> VideoClip {
        with { $0.isReversed = true }
    }

    /// Drop the source's audio track from the composition. Use ``withAudio(_:)`` to also
    /// substitute a different audio file.
    public func muted() -> VideoClip {
        with { $0.isMuted = true }
    }

    /// Apply one or more ``Filter``s to this clip. Filters run per frame in kadr's
    /// compositor, with no extra encode (until 1.5 a filtered clip was pre-rendered).
    /// See ``Filter`` for the available presets and parameter ranges.
    ///
    /// Multiple `.filter(_:)` calls accumulate; you can also pass several filters in
    /// one call. Order matters: filters are applied left-to-right, top-to-bottom.
    ///
    /// ```swift
    /// .filter(.brightness(0.1))
    ///     .filter(.contrast(1.2))            // chained — same as below
    ///
    /// .filter(.brightness(0.1), .contrast(1.2))   // single call
    /// ```
    public func filter(_ filters: Filter...) -> VideoClip {
        with {
            $0.filters += filters
            // Append ids for the new filters only. Regenerating the whole array —
            // which is what happened before v0.18 — handed every existing filter a
            // new identity on each append, so an animation bound with
            // `filterAnimation(for:)` was orphaned by the next `.filter(_:)` call.
            $0.filterIDs += filters.map { _ in FilterID.generate() }
            $0.filterAnimations += Array(repeating: nil, count: filters.count)
        }
    }

    /// Apply a single ``Filter`` with a clip-relative keyframe animation driving the
    /// filter's primary scalar parameter. Animation timing is **clip-relative** —
    /// `.at(0.0, ...)` maps to the clip's first frame (after trim, before speed scaling).
    /// Filters without a primary scalar (.mono, .lut, .chromaKey) ignore the animation
    /// at engine evaluation; the static filter applies as if no animation were set.
    /// Added in v0.8.2.
    ///
    /// ```swift
    /// // Sepia fades in over the first 2 seconds
    /// VideoClip(url: clipURL).trimmed(to: 0...5)
    ///     .filter(.sepia(intensity: 0), animation: .keyframes([
    ///         .at(0.0, value: 0),
    ///         .at(2.0, value: 1.0),
    ///     ]))
    /// ```
    public func filter(_ filter: Filter, animation: Animation<Double>) -> VideoClip {
        with {
            $0.filters.append(filter)
            $0.filterIDs.append(FilterID.generate())
            $0.filterAnimations.append(animation)
        }
    }

    /// Apply a single ``Filter`` under an identity you choose, rather than a
    /// generated one.
    ///
    /// Every other `filter` modifier calls ``FilterID/generate()``, which is right
    /// when the filter is new and wrong when it is not. A caller restoring a clip
    /// it saved earlier — or rebuilding one across an undo boundary — already holds
    /// the identity that its animations and its UI selection are keyed to, and
    /// generating a fresh one silently breaks both.
    ///
    /// ```swift
    /// clip.filter(.sepia(intensity: 0.4), id: savedID)
    /// ```
    ///
    /// Added in v0.21.
    public func filter(_ filter: Filter, id: FilterID, animation: Animation<Double>? = nil) -> VideoClip {
        with {
            $0.filters.append(filter)
            $0.filterIDs.append(id)
            $0.filterAnimations.append(animation)
        }
    }

    /// Set this clip's audio volume. `1.0` (the default) is the source's own level,
    /// `0.5` is half, `0.0` is silence. Values outside `0.0...` are clamped by
    /// AVFoundation, matching ``AudioTrack/volume(_:)``.
    ///
    /// Applies to whichever audio the clip contributes — the source asset's, or the
    /// replacement supplied by ``withAudio(_:)``.
    ///
    /// ```swift
    /// VideoClip(url: interview)          // keep the dialogue
    /// VideoClip(url: broll).volume(0.3)  // duck the b-roll under it
    /// ```
    ///
    /// Composes with transitions: a crossfade over a clip at `0.3` ramps to and from
    /// `0.3` rather than to full scale, so the clip does not jump to full volume in
    /// the middle of a dissolve. Added in v0.18.
    public func volume(_ level: Double) -> VideoClip {
        with { $0.volumeLevel = level }
    }

    /// Replace the source's audio with the audio from `audioURL` (mutes the original).
    /// If the replacement audio is longer than the clip, it is truncated; if shorter, it
    /// is not looped.
    public func withAudio(_ audioURL: URL) -> VideoClip {
        with { $0.isMuted = true; $0.replacementAudioURL = audioURL }
    }

    /// Assign a stable identifier so callers can address this clip by ID across reorders
    /// or trims. See ``ClipID`` for guidelines on choosing IDs.
    public func id(_ id: ClipID) -> VideoClip {
        with { $0.clipID = id }
    }

    /// Pin this clip to an explicit composition start time. The clip opts out of the
    /// implicit linear chain and becomes a free-floating parallel track anchored at
    /// `time` on the composition's timeline.
    ///
    /// ```swift
    /// Video {
    ///     VideoClip(url: main).trimmed(to: 0...10)
    ///     VideoClip(url: pip).trimmed(to: 0...3).at(time: CMTime(seconds: 2, preferredTimescale: 600))
    /// }
    /// ```
    ///
    public func at(time: CMTime) -> VideoClip {
        with { $0.startTime = time }
    }

    /// Pin this clip to an explicit composition start time, in seconds. Convenience
    /// overload of ``at(time:)-(CMTime)``.
    public func at(time: TimeInterval) -> VideoClip {
        at(time: CMTime(seconds: time, preferredTimescale: 600))
    }

    /// Apply a per-clip affine transform in the engine's render space.
    ///
    /// `Transform` composes with the engine's built-in aspect-fill scaling — the clip's
    /// natural content fills the canvas, then the transform's `scale`, `rotation`, and
    /// `center` reposition it. Pass `.identity` (default-initialized `Transform`) for a
    /// no-op base. Calling `.transform(_:)` again replaces the previous value (transforms
    /// don't accumulate). Added in v0.8.
    ///
    /// ```swift
    /// // Picture-in-picture pinned to the top-right corner at 40% scale
    /// VideoClip(url: pip)
    ///     .trimmed(to: 0...3)
    ///     .transform(Transform(center: .topRight, scale: 0.4, anchor: .topRight))
    /// ```
    public func transform(_ transform: Transform) -> VideoClip {
        with { $0.transform = transform }
    }

    /// Apply a per-clip transform with an animation that drives it over the clip's
    /// lifetime. The static `base` is used outside the animation's keyframes range
    /// (or for keyframes the engine couldn't evaluate). Pass `Transform.identity` for
    /// a "pure animation" with no static base. Animation timing is **clip-relative** —
    /// `.at(0.0, ...)` means the clip's first frame, not composition t=0. Added in v0.8.
    ///
    /// ```swift
    /// // Ken Burns zoom-pan on a still image
    /// ImageClip(photo, duration: 5.0)
    ///     .transform(.identity, animation: .keyframes([
    ///         .at(0.0, value: Transform(scale: 1.0)),
    ///         .at(5.0, value: Transform(scale: 1.3)),
    ///     ], timing: .easeInOut))
    /// ```
    public func transform(_ base: Transform, animation: Animation<Transform>) -> VideoClip {
        with { $0.transform = base; $0.transformAnimation = animation }
    }

    /// Set this clip's opacity in `0...1`. `1.0` (the default when not set) is fully
    /// opaque; `0.0` is fully transparent. Added in v0.8.
    public func opacity(_ opacity: Double) -> VideoClip {
        with { $0.opacity = opacity }
    }

    /// Animate this clip's opacity over its lifetime. `base` is used outside the
    /// animation's keyframes range. Animation timing is clip-relative. Added in v0.8.
    ///
    /// ```swift
    /// // Fade-in then hold
    /// VideoClip(url: clipURL).trimmed(to: 0...3)
    ///     .opacity(1.0, animation: .keyframes([
    ///         .at(0.0, value: 0.0),
    ///         .at(0.5, value: 1.0),
    ///     ]))
    /// ```
    public func opacity(_ base: Double, animation: Animation<Double>) -> VideoClip {
        with { $0.opacity = base; $0.opacityAnimation = animation }
    }

    /// Mixes the clip's colours with the layers below it, the clips and Tracks
    /// declared before it that play at the same time, instead of drawing over them.
    ///
    /// ```swift
    /// VideoClip(url: lightLeak).trimmed(to: 0...6).at(time: 0).blendMode(.screen)
    /// ```
    ///
    /// See ``BlendMode``. Pass `nil` to go back to drawing over them. Added in 1.6.
    public func blendMode(_ mode: BlendMode?) -> VideoClip {
        with { $0.blendMode = mode }
    }

    /// Places the clip in `region`, a part of the frame, instead of the whole of it.
    ///
    /// ```swift
    /// VideoClip(url: reaction).trimmed(to: 0...8).at(time: 0).placed(in: .rightHalf)
    /// ```
    ///
    /// The clip fills the region as it would the frame, centred, and is cut off at its
    /// edges. Its ``transform(_:)`` works inside the region. ``Split`` and ``Grid``
    /// place clips side by side for you. Pass `nil` for the whole frame. Added in 1.6.
    public func placed(in region: Region?) -> VideoClip {
        with { $0.region = region }
    }

    /// Fits the clip into its frame, the video's or its ``Region``, instead of filling
    /// it: the whole picture shows, and `background` is drawn in the bars its shape
    /// leaves.
    ///
    /// ```swift
    /// Video {
    ///     VideoClip(url: portraitClip).fit(background: .blur())
    /// }
    /// .preset(.cinema)
    /// ```
    ///
    /// See ``FitBackground``. ``fill()`` goes back to filling. Added in 1.6.
    public func fit(background: FitBackground = .clear) -> VideoClip {
        with { $0.fitBackground = background }
    }

    /// Fills the clip's frame, cropping what doesn't fit: the default, undoing
    /// ``fit(background:)``. Added in 1.6.
    public func fill() -> VideoClip {
        with { $0.fitBackground = nil }
    }

    /// Append a ``Compositor`` to this clip. Compositors run after ``Filter``s, per
    /// frame; multiple `.compositor` calls accumulate in declaration order. See the
    /// ``Compositor`` documentation for the per-frame contract.
    public func compositor(_ compositor: any Compositor) -> VideoClip {
        with { $0.compositors.append(compositor) }
    }

    /// Append an inline closure-backed ``Compositor``. Convenient for one-off
    /// transformations:
    ///
    /// ```swift
    /// VideoClip(url: clipURL).compositor { image, _ in
    ///     image.applyingFilter("CIColorInvert")
    /// }
    /// ```
    public func compositor(_ body: @Sendable @escaping (CIImage, CompositorContext) -> CIImage) -> VideoClip {
        compositor(ClosureCompositor(body: body))
    }

    /// Crop this clip to a rectangular region, scaling the result to fill the clip's
    /// original frame ("reframe / zoom-in" semantics). Mirrors the composition-wide
    /// ``Video/crop(at:size:anchor:)`` shape but operates per-clip.
    ///
    /// ```swift
    /// VideoClip(url: clipURL)
    ///     .crop(at: .center, size: .normalized(width: 0.5, height: 0.5))
    /// ```
    ///
    /// `position` is where the crop's `anchor` lands within the clip's source frame, in
    /// the same coordinate system as overlays. Default `anchor` is `.center` so the
    /// most common case — "crop to the middle X%" — reads naturally.
    ///
    /// **Implementation:** appends a ``CropEffect`` to the clip's ``effects`` (before
    /// 1.5, an anonymous compositor). Multiple `.crop` calls accumulate
    /// — each subsequent crop further crops the result of the previous, in declaration
    /// order. If the crop's aspect ratio doesn't match the source frame's, the cropped
    /// region is stretched to fill (no letterbox). For aspect-preserved letterbox or
    /// composition-wide cropping, use ``Video/crop(at:size:anchor:)``.
    public func crop(at position: Position, size: Size, anchor: Anchor = .center) -> VideoClip {
        effect(CropEffect(position: position, size: size, anchor: anchor))
    }

    /// Adds a ``VideoEffect`` to this clip. Effects run per frame, after the clip's
    /// ``filters`` and ``compositors``, in the order they were added. Added in 1.5.
    public func effect(_ effect: any VideoEffect) -> VideoClip {
        with { $0.effects.append(effect) }
    }

    /// Mask this clip with an alpha mask image. Pixels under fully-opaque mask alpha
    /// pass through; pixels under fully-transparent mask alpha become transparent.
    /// Anti-aliased mask edges produce proportional alpha — useful for soft-edge or
    /// shape-cropped looks (circular bug, irregular cutouts, vignettes).
    ///
    /// ```swift
    /// VideoClip(url: clipURL).mask(circularMask)
    /// ```
    ///
    /// **Sizing**: the mask is stretched to fit each frame's extent. Authoring masks at
    /// the composition's preset resolution avoids distortion when aspect ratios differ.
    ///
    /// **Implementation**: appends a ``MaskEffect`` to the clip's ``effects`` (before
    /// 1.5, an anonymous compositor). Multiple `.mask` calls accumulate; each subsequent
    /// mask further restricts the visible region (logical AND of mask alphas).
    public func mask(_ mask: CIImage) -> VideoClip {
        effect(MaskEffect(mask: mask))
    }

    /// Mask this clip with a `PlatformImage` (UIImage / NSImage). Convenience overload —
    /// extracts a `CIImage` from the platform image and delegates to ``mask(_:)-(CIImage)``.
    /// If the image can't be converted to a `CIImage`, this clip passes through unchanged.
    public func mask(_ mask: PlatformImage) -> VideoClip {
        guard let ci = MaskCompositor.ciImage(from: mask) else { return self }
        return self.mask(ci)
    }

    /// Extract a thumbnail at a `CMTime` offset for frame-accurate selection.
    public func thumbnail(at time: CMTime) async throws -> PlatformImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let cgImage = try await generator.image(at: time).image
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #elseif canImport(AppKit)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #endif
    }

    /// Extract a thumbnail at a `TimeInterval` offset. Convenience overload.
    public func thumbnail(at time: TimeInterval = 0) async throws -> PlatformImage {
        try await thumbnail(at: CMTime(seconds: time, preferredTimescale: 600))
    }
}
