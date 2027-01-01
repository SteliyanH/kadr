import Foundation
import CoreMedia

/// A still image displayed for a fixed duration.
///
/// ```swift
/// ImageClip(heroImage, duration: 5.0)
///     .background(.black)
///     .withAudio(narrationURL)
/// ```
///
/// The duration parameter accepts both `CMTime` (frame-accurate) and `TimeInterval`
/// (ergonomic) forms.
public struct ImageClip: Clip, Sendable {
    /// The image rendered for the clip's duration.
    public internal(set) var image: PlatformImage
    internal var _duration: CMTime

    /// Solid color drawn behind the image to fill the render canvas. `nil` means
    /// transparent / black. Set via ``background(_:)``.
    public internal(set) var backgroundColor: PlatformColor?

    /// Audio file played alongside the image for the clip's duration, or `nil`. Set via
    /// ``withAudio(_:)``.
    public internal(set) var audioURL: URL?

    /// Stable identifier for addressing this clip across reorders or trims, set via
    /// ``id(_:)``. `nil` if no ID has been assigned.
    public internal(set) var clipID: ClipID?

    /// Explicit composition start time, set via ``at(time:)-(CMTime)`` /
    /// ``at(time:)-(TimeInterval)``. `nil` (default) participates in the implicit chain.
    /// See ``Clip/startTime`` for the v0.6 surface contract.
    public internal(set) var startTime: CMTime?

    /// Optional per-clip affine transform applied in the engine's render space. `nil`
    /// (default) leaves the clip's natural aspect-fill layout unchanged. Set via
    /// ``transform(_:)``. Added in v0.8.
    public internal(set) var transform: Transform?

    /// Optional keyframe animation driving ``transform`` over the clip's lifetime.
    /// Set via ``transform(_:animation:)``. Added in v0.8.
    public internal(set) var transformAnimation: Animation<Transform>?

    /// Optional per-clip opacity in `0...1`. `nil` (default) means fully opaque.
    /// Set via ``opacity(_:)``. Added in v0.8.
    public internal(set) var opacity: Double?

    /// Optional keyframe animation driving ``opacity`` over the clip's lifetime.
    /// Set via ``opacity(_:animation:)``. Added in v0.8.
    public internal(set) var opacityAnimation: Animation<Double>?

    /// Effects applied to this clip in the order they were added. Set via
    /// ``effect(_:)``. Added in 1.5.
    public internal(set) var effects: [any VideoEffect]

    /// How the image mixes with the layers below it, or `nil` to draw it over them.
    /// Set via ``blendMode(_:)``. Added in 1.6.
    public internal(set) var blendMode: BlendMode?

    /// The part of the frame the image is placed in, or `nil` for the whole frame.
    /// Set via ``placed(in:)``. Added in 1.6.
    public internal(set) var region: Region?

    /// What's drawn around the image when it's fitted into its frame, or `nil` to fill
    /// the frame. Set via ``fit(background:)``. Added in 1.6.
    public internal(set) var fitBackground: FitBackground?

    public var duration: CMTime { _duration }

    /// Image clip with a `CMTime` duration for frame-accurate precision.
    public init(_ image: PlatformImage, duration: CMTime) {
        self.image = image
        self._duration = duration
        self.backgroundColor = nil
        self.audioURL = nil
        self.clipID = nil
        self.startTime = nil
        self.transform = nil
        self.transformAnimation = nil
        self.opacity = nil
        self.opacityAnimation = nil
        self.effects = []
        self.blendMode = nil
        self.region = nil
        self.fitBackground = nil
    }

    /// Image clip with a `TimeInterval` duration. Convenience overload.
    public init(_ image: PlatformImage, duration: TimeInterval = 3.0) {
        self.init(image, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    /// A copy with `mutate` applied. Every modifier goes through it, so a new stored
    /// property can't be dropped by one that forgets to copy it.
    func with(_ mutate: (inout ImageClip) -> Void) -> ImageClip {
        var copy = self
        mutate(&copy)
        return copy
    }

    /// Adds a ``VideoEffect`` to this clip. Effects run per frame in the order they
    /// were added, on the image at the size it takes up in the frame, before the clip's
    /// transform. Added in 1.5.
    public func effect(_ effect: any VideoEffect) -> ImageClip {
        with { $0.effects.append(effect) }
    }

    /// Fill the area outside the image (when aspect-ratio doesn't match the export preset)
    /// with `color`. Defaults to transparent if not set.
    public func background(_ color: PlatformColor) -> ImageClip {
        with { $0.backgroundColor = color }
    }

    /// Attach an audio track that plays for this clip's duration. If the audio is longer
    /// than the clip, it is truncated.
    public func withAudio(_ audioURL: URL) -> ImageClip {
        with { $0.audioURL = audioURL }
    }

    /// Override the duration with a `CMTime` for frame-accurate precision.
    public func duration(_ duration: CMTime) -> ImageClip {
        with { $0._duration = duration }
    }

    /// Override the duration with a `TimeInterval`. Convenience overload.
    public func duration(_ duration: TimeInterval) -> ImageClip {
        self.duration(CMTime(seconds: duration, preferredTimescale: 600))
    }

    /// Assign a stable identifier so callers can address this clip by ID across reorders
    /// or trims. See ``ClipID`` for guidelines on choosing IDs.
    public func id(_ id: ClipID) -> ImageClip {
        with { $0.clipID = id }
    }

    /// Pin this clip to an explicit composition start time. See ``Clip/startTime`` for
    /// the contract.
    public func at(time: CMTime) -> ImageClip {
        with { $0.startTime = time }
    }

    /// Pin this clip to an explicit composition start time, in seconds.
    public func at(time: TimeInterval) -> ImageClip {
        at(time: CMTime(seconds: time, preferredTimescale: 600))
    }

    /// Apply a per-clip affine transform in the engine's render space. See
    /// ``Kadr/Transform`` and ``Kadr/VideoClip/transform(_:)`` for the contract.
    /// Added in v0.8.
    public func transform(_ transform: Transform) -> ImageClip {
        with { $0.transform = transform }
    }

    /// Apply a per-clip transform with a clip-relative keyframe animation. See
    /// ``Kadr/VideoClip/transform(_:animation:)`` for the contract. Added in v0.8.
    public func transform(_ base: Transform, animation: Animation<Transform>) -> ImageClip {
        with { $0.transform = base; $0.transformAnimation = animation }
    }

    /// Set this clip's opacity in `0...1`. Added in v0.8.
    public func opacity(_ opacity: Double) -> ImageClip {
        with { $0.opacity = opacity }
    }

    /// Animate this clip's opacity over its lifetime. Animation timing is
    /// clip-relative. Added in v0.8.
    public func opacity(_ base: Double, animation: Animation<Double>) -> ImageClip {
        with { $0.opacity = base; $0.opacityAnimation = animation }
    }

    /// Mixes the image's colours with the layers below it instead of drawing over
    /// them. See ``BlendMode`` and ``VideoClip/blendMode(_:)``. Added in 1.6.
    public func blendMode(_ mode: BlendMode?) -> ImageClip {
        with { $0.blendMode = mode }
    }

    /// Places the image in `region`, a part of the frame, instead of the whole of it.
    /// See ``Region`` and ``VideoClip/placed(in:)``. Added in 1.6.
    public func placed(in region: Region?) -> ImageClip {
        with { $0.region = region }
    }

    /// Fits the image into its frame instead of filling it, with `background` in the
    /// bars. See ``FitBackground`` and ``VideoClip/fit(background:)``. Unlike
    /// ``background(_:)``, it works in a ``Region`` and can blur. Added in 1.6.
    public func fit(background: FitBackground = .clear) -> ImageClip {
        with { $0.fitBackground = background }
    }

    /// Fills the image's frame, cropping what doesn't fit: the default, undoing
    /// ``fit(background:)``. Added in 1.6.
    public func fill() -> ImageClip {
        with { $0.fitBackground = nil }
    }
}
