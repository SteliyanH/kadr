import CoreImage
import CoreMedia
import Foundation
import Metal

/// Code that changes a clip's frames. It runs per frame in kadr's compositor, with no
/// pre-render pass.
///
/// A stateless effect conforms to both `VideoEffect` and ``VideoEffectRenderer`` and
/// writes one method:
///
/// ```swift
/// struct Grain: VideoEffect, VideoEffectRenderer {
///     var amount = 0.1
///     func render(_ image: CIImage, context: EffectContext) -> CIImage {
///         let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
///             .cropped(to: image.extent)
///             .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: amount)])
///         return noise.composited(over: image)
///     }
/// }
///
/// VideoClip(url: clipURL).effect(Grain())
/// ```
///
/// An effect that needs slow work first (loading a model, analysing the source)
/// does it in ``prepare(for:in:)`` and returns a renderer holding the result.
/// `prepare` runs once per export, preview or thumbnail request, for each clip the
/// effect is attached to, so one effect value can be shared between clips.
///
/// A clip's effects run after its ``Filter``s and ``Compositor``s, in the order they
/// were added, on the frame upright at the source's size, before the clip is scaled
/// into the video's frame. Added in 1.5.
public protocol VideoEffect: Sendable {
    /// Prepares the effect for one place it's used. The default returns `self` when
    /// the effect is its own renderer.
    func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer
}

/// A prepared ``VideoEffect``: called once per frame, synchronously, on the render
/// queue. Keep it fast; anything slow belongs in ``VideoEffect/prepare(for:in:)``.
public protocol VideoEffectRenderer: Sendable {
    /// The frame with the effect applied. `image` is the clip's frame, upright, with
    /// its origin at zero; what's drawn outside its extent is cropped.
    func render(_ image: CIImage, context: EffectContext) -> CIImage
}

extension VideoEffect where Self: VideoEffectRenderer {
    public func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer {
        self
    }
}

/// What an effect is prepared with: one per export, preview or thumbnail request.
public struct EffectSetup: @unchecked Sendable {
    /// The size of the video's frame, in pixels.
    public let renderSize: CGSize
    /// Frames per second of the export.
    public let frameRate: Int
    /// A Core Image context to render intermediates with, shared by every effect.
    /// It has no working colour space, like the compositor's: images hold the
    /// decoded, gamma-encoded values.
    public let ciContext: CIContext
    /// The Metal device the compositor renders on, for effects with their own kernels.
    public let device: (any MTLDevice)?

    public init(renderSize: CGSize, frameRate: Int, ciContext: CIContext, device: (any MTLDevice)?) {
        self.renderSize = renderSize
        self.frameRate = frameRate
        self.ciContext = ciContext
        self.device = device
    }
}

/// Where an effect is attached.
public enum EffectTarget: Sendable {
    /// A clip, with what's known about it before rendering.
    case clip(EffectClipInfo)
    /// A ``Track``: the effect draws on its clips composited together, on the
    /// video's frame. The value is the Track's ``ClipID``, if it has one.
    case track(ClipID?)
    /// The whole video, on its frame, before overlays. The frame is opaque: black
    /// where no clip is drawn.
    case video
}

/// A clip an effect is prepared for.
public struct EffectClipInfo: Sendable {
    public let id: ClipID?
    /// How long the clip plays, after trim and speed.
    public let duration: CMTime
    /// The file the clip's frames come from, for a ``VideoClip``.
    public let sourceURL: URL?
    /// The part of ``sourceURL`` the clip plays, for a ``VideoClip``.
    public let sourceTimeRange: CMTimeRange?

    public init(id: ClipID?, duration: CMTime, sourceURL: URL? = nil, sourceTimeRange: CMTimeRange? = nil) {
        self.id = id
        self.duration = duration
        self.sourceURL = sourceURL
        self.sourceTimeRange = sourceTimeRange
    }
}

/// What a renderer knows about the frame it's drawing. A struct, so fields can be
/// added in minor releases.
public struct EffectContext: Sendable {
    /// Time since the start of the clip the effect is attached to.
    public let time: CMTime
    /// Time since the start of the video.
    public let compositionTime: CMTime
    /// How long the clip plays.
    public let duration: CMTime
    /// The size of the video's frame, in pixels. For an effect on a clip placed in a
    /// ``Region``, the size of the region: the frame the clip fills.
    public let renderSize: CGSize

    public init(time: CMTime, compositionTime: CMTime, duration: CMTime, renderSize: CGSize) {
        self.time = time
        self.compositionTime = compositionTime
        self.duration = duration
        self.renderSize = renderSize
    }
}
