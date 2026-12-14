import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import SwiftUI

/// A clip drawn by a SwiftUI view, once per frame: a chart that grows, a counter
/// that ticks, a title card laid out with SwiftUI.
///
/// ```swift
/// let video = Video {
///     ViewClip(duration: 4) { context in
///         VStack {
///             Text("Monthly revenue").font(.largeTitle.bold())
///             Chart(sales) { sale in
///                 BarMark(x: .value("Month", sale.month),
///                         y: .value("Revenue", sale.amount * context.progress))
///             }
///         }
///         .padding(60)
///         .background(.white)
///     }
///     VideoClip(url: clipURL)
/// }
/// ```
///
/// The closure gets a ``ViewContext`` with the time, the progress through the clip
/// and the frame number; drive the view from those, as SwiftUI's own animations
/// don't run between frames. The view is laid out at the size of the video's frame,
/// or of its ``Region`` if it's placed in one, at a scale of `1`, so a point is a
/// pixel. Pass `size:` to draw it at a size of its own, which then fills the frame
/// as any clip does.
///
/// A ViewClip is a ``RenderableClip``, so it chains, layers, takes transitions and
/// transforms like any other clip. Where the view draws nothing the clip is clear,
/// and the layers below show. Added in 1.6.
public struct ViewClip: RenderableClip, Sendable {

    private let content: @MainActor @Sendable (ViewContext) -> AnyView

    public let duration: CMTime
    /// The size to draw the view at, in pixels, or `nil` for the frame it fills.
    public let size: CGSize?
    public private(set) var clipID: ClipID?
    public private(set) var startTime: CMTime?
    public private(set) var transform: Transform?
    public private(set) var transformAnimation: Animation<Transform>?
    public private(set) var opacity: Double?
    public private(set) var opacityAnimation: Animation<Double>?
    public private(set) var blendMode: BlendMode?
    public private(set) var region: Region?
    public private(set) var fitBackground: FitBackground?

    /// A clip `duration` long, drawn by `content` once per frame.
    public init<Content: View>(
        duration: CMTime,
        size: CGSize? = nil,
        @ViewBuilder content: @escaping @MainActor @Sendable (ViewContext) -> Content
    ) {
        self.duration = duration
        self.size = size
        self.content = { AnyView(content($0)) }
    }

    /// A clip `duration` seconds long, drawn by `content` once per frame.
    public init<Content: View>(
        duration: TimeInterval,
        size: CGSize? = nil,
        @ViewBuilder content: @escaping @MainActor @Sendable (ViewContext) -> Content
    ) {
        self.init(duration: CMTime(seconds: duration, preferredTimescale: 600), size: size, content: content)
    }

    public func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource {
        Source(
            renderer: ViewFrameRenderer(frameRate: setup.frameRate, content: content),
            size: size ?? (region ?? .full).rect(in: setup.renderSize).size,
            duration: duration.seconds
        )
    }

    private struct Source: ClipFrameSource {
        let renderer: ViewFrameRenderer
        let size: CGSize
        let duration: Double
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            renderer.image(at: time.seconds, duration: duration, size: size)
        }
    }

    private func with(_ mutate: (inout ViewClip) -> Void) -> ViewClip {
        var copy = self
        mutate(&copy)
        return copy
    }

    // MARK: - Modifiers

    /// Assigns a stable identifier, so callers can address the clip across edits. See
    /// ``ClipID``.
    public func id(_ id: ClipID) -> ViewClip { with { $0.clipID = id } }

    /// Plays the clip on a layer of its own from `time`, over the main timeline.
    public func at(time: CMTime) -> ViewClip { with { $0.startTime = time } }

    /// Plays the clip on a layer of its own from `time` seconds, over the main timeline.
    public func at(time: TimeInterval) -> ViewClip { at(time: CMTime(seconds: time, preferredTimescale: 600)) }

    /// Moves, scales or rotates the clip in its frame. See ``Transform``.
    public func transform(_ transform: Transform) -> ViewClip { with { $0.transform = transform } }

    /// Animates the clip's ``Transform`` over its lifetime, in clip-relative time.
    public func transform(_ base: Transform, animation: Animation<Transform>) -> ViewClip {
        with { $0.transform = base; $0.transformAnimation = animation }
    }

    /// Makes the clip see-through, from `0` (invisible) to `1` (opaque).
    public func opacity(_ opacity: Double) -> ViewClip { with { $0.opacity = opacity } }

    /// Animates the clip's opacity over its lifetime, in clip-relative time.
    public func opacity(_ base: Double, animation: Animation<Double>) -> ViewClip {
        with { $0.opacity = base; $0.opacityAnimation = animation }
    }

    /// Mixes the clip with the layers below it. See ``BlendMode``.
    public func blendMode(_ mode: BlendMode?) -> ViewClip { with { $0.blendMode = mode } }

    /// Places the clip in `region`, a part of the frame; the view is laid out at the
    /// region's size. See ``Region``.
    public func placed(in region: Region?) -> ViewClip { with { $0.region = region } }

    /// Fits a clip drawn at its own `size` into its frame instead of filling it. See
    /// ``FitBackground``.
    public func fit(background: FitBackground = .clear) -> ViewClip { with { $0.fitBackground = background } }
}
