import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import SwiftUI

/// An overlay drawn by a SwiftUI view, once per frame: a live counter, a badge, a
/// lower third laid out with SwiftUI.
///
/// ```swift
/// let video = Video {
///     VideoClip(url: clipURL)
/// }
/// .overlay(
///     ViewOverlay { context in
///         Text("\(Int(context.time * 12)) km")
///             .font(.system(size: 64, weight: .bold).monospacedDigit())
///             .foregroundStyle(.white)
///             .padding(24)
///             .background(.black.opacity(0.5), in: .capsule)
///     }
///     .position(.normalized(x: 0.5, y: 0.85))
/// )
/// ```
///
/// The closure gets a ``ViewContext`` counted from when the overlay appears: the
/// start of the video, or of ``visible(during:)-(CMTimeRange)``. Without a
/// ``size(_:)`` the view is drawn at its own size, which may change from frame to
/// frame; with one it's laid out at that size. Like the other overlays it sits at
/// ``position(_:)``, by its ``anchor(_:)``. It's drawn by kadr's compositor, so it
/// shows in previews and thumbnails exactly as in the export. Added in 1.6.
public struct ViewOverlay: OverlayRenderable, Sendable {

    private let content: @MainActor @Sendable (ViewContext) -> AnyView

    public private(set) var position: Position = .normalized(x: 0.5, y: 0.5)
    public private(set) var size: Size?
    public private(set) var anchor: Anchor = .center
    public private(set) var opacity: Double = 1
    public private(set) var layerID: LayerID?
    public private(set) var visibilityRange: CMTimeRange?
    public private(set) var positionAnimation: Animation<Position>?
    public private(set) var sizeAnimation: Animation<Size>?

    /// An overlay drawn by `content` once per frame, in the middle of the frame.
    public init<Content: View>(@ViewBuilder content: @escaping @MainActor @Sendable (ViewContext) -> Content) {
        self.content = { AnyView(content($0)) }
    }

    public func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource {
        Source(
            renderer: ViewFrameRenderer(frameRate: setup.frameRate, content: content),
            size: size, visibilityRange: visibilityRange
        )
    }

    private struct Source: OverlayFrameSource {
        let renderer: ViewFrameRenderer
        let size: Size?
        let visibilityRange: CMTimeRange?
        func image(at time: CMTime, context: EffectContext) -> CIImage? {
            let start = visibilityRange?.start ?? .zero
            let duration = visibilityRange?.duration ?? context.duration
            return renderer.image(
                at: CMTimeSubtract(time, start).seconds,
                duration: duration.seconds,
                size: size?.resolved(in: context.renderSize)
            )
        }
    }

    private func with(_ mutate: (inout ViewOverlay) -> Void) -> ViewOverlay {
        var copy = self
        mutate(&copy)
        return copy
    }

    // MARK: - Modifiers

    /// Where the overlay's ``anchor(_:)`` point sits on the frame.
    public func position(_ position: Position) -> ViewOverlay { with { $0.position = position } }

    /// Moves the overlay over time, in composition time.
    public func position(_ base: Position, animation: Animation<Position>) -> ViewOverlay {
        with { $0.position = base; $0.positionAnimation = animation }
    }

    /// Lays the view out at `size` instead of its own size.
    public func size(_ size: Size) -> ViewOverlay { with { $0.size = size } }

    /// Resizes the overlay over time, in composition time. The view is laid out at
    /// `base` and scaled to the animated size.
    public func size(_ base: Size, animation: Animation<Size>) -> ViewOverlay {
        with { $0.size = base; $0.sizeAnimation = animation }
    }

    /// Which point of the overlay sits at its ``position(_:)``.
    public func anchor(_ anchor: Anchor) -> ViewOverlay { with { $0.anchor = anchor } }

    /// Makes the overlay see-through, from `0` (invisible) to `1` (opaque).
    public func opacity(_ opacity: Double) -> ViewOverlay { with { $0.opacity = opacity } }

    /// Assigns a stable identifier. See ``LayerID``.
    public func id(_ layerID: LayerID) -> ViewOverlay { with { $0.layerID = layerID } }

    /// Shows the overlay only during `range`; its ``ViewContext`` counts from the
    /// range's start.
    public func visible(during range: CMTimeRange) -> ViewOverlay { with { $0.visibilityRange = range } }

    /// Shows the overlay only between two times, in seconds.
    public func visible(during range: ClosedRange<TimeInterval>) -> ViewOverlay {
        visible(during: CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 600)
        ))
    }
}
