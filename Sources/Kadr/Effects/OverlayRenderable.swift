import CoreImage
import CoreMedia
import Foundation

/// An overlay drawn per frame by code: animated captions, a live chart, a ticker.
///
/// ```swift
/// struct Counter: OverlayRenderable, OverlayFrameSource {
///     var position: Position = .normalized(x: 0.5, y: 0.9)
///     var size: Size?
///     var anchor: Kadr.Anchor = .center   // SwiftUI has an `Anchor` too
///     var opacity: Double = 1
///     var layerID: LayerID?
///
///     func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource { self }
///
///     func image(at time: CMTime, context: EffectContext) -> CIImage? {
///         let text = CIFilter(name: "CITextImageGenerator", parameters: [
///             "inputText": String(format: "%.1f", time.seconds), "inputFontSize": 48,
///         ])
///         return text?.outputImage
///     }
/// }
///
/// Video { VideoClip(url: clipURL) }.overlay(Counter())
/// ```
///
/// It's placed like any ``Overlay``: by its `position`, `size` (its image's own size
/// when `nil`), `anchor`, `opacity`, `visibilityRange` and layout animations. It's
/// drawn in kadr's compositor, so it also shows in previews, and it isn't affected by
/// the iOS Simulator's overlay crash. Until kadr 1.6 it's drawn below the built-in
/// overlays (text, image, sticker), whatever the order they were added in.
///
/// An overlay that is neither one of kadr's nor an `OverlayRenderable` makes the
/// export throw. Before 1.5 it was drawn as nothing. Added in 1.5.
public protocol OverlayRenderable: Overlay {
    /// Prepares the overlay once per export, preview or thumbnail request.
    func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource
}

/// A prepared ``OverlayRenderable``: draws each frame, synchronously.
public protocol OverlayFrameSource: Sendable {
    /// The overlay's image at `time`, composition time, or `nil` to draw nothing on
    /// this frame. Its extent's size is the overlay's natural size.
    func image(at time: CMTime, context: EffectContext) -> CIImage?
}

/// An ``OverlayRenderable`` prepared for one build, with the geometry to place it.
struct PreparedOverlay: Sendable {
    let source: any OverlayFrameSource
    let position: Position
    let size: Size?
    let anchor: Anchor
    let opacity: Double
    let visibilityRange: CMTimeRange?
    let positionAnimation: Animation<Position>?
    let sizeAnimation: Animation<Size>?
    let duration: CMTime

    init(_ overlay: any OverlayRenderable, duration: CMTime, setup: EffectSetup) async throws {
        self.source = try await overlay.prepare(in: setup)
        self.position = overlay.position
        self.size = overlay.size
        self.anchor = overlay.anchor
        self.opacity = overlay.opacity
        self.visibilityRange = overlay.visibilityRange
        self.positionAnimation = overlay.positionAnimation
        self.sizeAnimation = overlay.sizeAnimation
        self.duration = duration
    }

    /// `frame`, the video's frame, with the overlay drawn on it at `time`.
    func draw(over frame: CIImage, at time: CMTime, renderSize: CGSize) -> CIImage {
        if let visibilityRange, !visibilityRange.containsTime(time) { return frame }
        let context = EffectContext(time: time, compositionTime: time, duration: duration, renderSize: renderSize)
        guard let image = source.image(at: time, context: context),
              !image.extent.isInfinite, image.extent.width > 0, image.extent.height > 0 else { return frame }

        let natural = Size.pixels(width: Double(image.extent.width), height: Double(image.extent.height))
        // Laid out in top-left coordinates, as the built-in overlays are.
        let box = Layout.resolveFrame(
            position: positionAnimation?.value(at: time) ?? position,
            size: sizeAnimation?.value(at: time) ?? size ?? natural,
            anchor: anchor,
            in: renderSize
        )
        guard box.width > 0, box.height > 0 else { return frame }
        var placed = image
            .transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: box.width / image.extent.width, y: box.height / image.extent.height))
            .transformed(by: CGAffineTransform(translationX: box.minX, y: renderSize.height - box.maxY))
        if opacity < 1 {
            placed = placed.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(opacity, 0))),
            ])
        }
        return placed.composited(over: frame).cropped(to: CGRect(origin: .zero, size: renderSize))
    }
}

extension Video {
    /// The video's overlays, split into the ones Core Animation draws (kadr's own)
    /// and the ones the compositor draws. Throws for any other kind.
    func partitionedOverlays() throws -> (builtIn: [any Overlay], renderable: [any OverlayRenderable]) {
        try Self.partition(overlays)
    }

    static func partition(_ overlays: [any Overlay]) throws -> (builtIn: [any Overlay], renderable: [any OverlayRenderable]) {
        var builtIn: [any Overlay] = []
        var renderable: [any OverlayRenderable] = []
        for overlay in overlays {
            switch overlay {
            case is TextOverlay, is ImageOverlay, is StickerOverlay:
                builtIn.append(overlay)
            case let custom as any OverlayRenderable:
                renderable.append(custom)
            default:
                throw KadrError.unsupportedFormat(
                    "\(type(of: overlay)) isn't an overlay kadr can draw. Conform it to OverlayRenderable to draw it."
                )
            }
        }
        return (builtIn, renderable)
    }
}
