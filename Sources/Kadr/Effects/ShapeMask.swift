import CoreImage
import Foundation

/// A shape a clip is cut to: everything outside it is transparent.
///
/// ```swift
/// VideoClip(url: face)
///     .mask(.circle)
///     .transform(Transform(center: .bottomRight, scale: 0.3, anchor: .bottomRight))
/// ```
///
/// The shape is fitted to the part of the clip that's on screen, which is the clip's
/// frame filled into the video's frame, before any ``Transform``. A `.circle` on a
/// landscape clip in a portrait video is as wide as the video, not as wide as the
/// landscape source.
public enum MaskShape: Sendable, Equatable, Codable {
    /// The largest circle that fits, centred.
    case circle
    /// An ellipse touching all four edges.
    case ellipse
    /// The whole frame with rounded corners. `cornerRadius` is a fraction of the
    /// shorter side: `0` is square corners and `0.5` makes a capsule.
    case roundedRectangle(cornerRadius: Double)

    /// The whole frame with square corners. Useful with a feather, to soften the
    /// clip's edges.
    public static var rectangle: MaskShape { .roundedRectangle(cornerRadius: 0) }
}

/// Cuts a clip to a ``MaskShape``. ``VideoClip/mask(_:feather:)`` and
/// ``ImageClip/mask(_:feather:)`` add one.
///
/// Public and `Codable`, so a saved project keeps the shape. Added in 1.6.
public struct ShapeMaskEffect: IdentifiedEffect, VideoEffectRenderer, Equatable {
    public static let typeID: EffectTypeID = "kadr.shapeMask"

    /// The shape the clip is cut to.
    public var shape: MaskShape
    /// How far the edge fades, as a fraction of the shorter side of the shape's frame.
    /// `0` is a hard edge. The fade runs inwards, so the shape never grows.
    public var feather: Double

    public init(shape: MaskShape, feather: Double = 0) {
        self.shape = shape
        self.feather = feather
    }

    public func render(_ image: CIImage, context: EffectContext) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let window = Self.visibleWindow(of: extent, renderSize: context.renderSize)
        let mask = Self.mask(shape, feather: feather, in: window).cropped(to: extent)
        return image.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: extent),
            kCIInputMaskImageKey: mask,
        ])
    }

    /// The part of a frame of `extent` that the engine shows when it fills the frame
    /// into a `renderSize` video: centred, with the video's shape.
    static func visibleWindow(of extent: CGRect, renderSize: CGSize) -> CGRect {
        guard renderSize.width > 0, renderSize.height > 0 else { return extent }
        let aspect = renderSize.width / renderSize.height
        var size = extent.size
        if size.width / size.height > aspect {
            size.width = size.height * aspect
        } else {
            size.height = size.width / aspect
        }
        return CGRect(
            x: extent.midX - size.width / 2, y: extent.midY - size.height / 2,
            width: size.width, height: size.height
        )
    }

    /// White where the shape is, clear outside it, with a soft edge `feather` wide.
    static func mask(_ shape: MaskShape, feather: Double, in window: CGRect) -> CIImage {
        let short = min(window.width, window.height)
        let soft = CGFloat(max(0, min(feather, 0.5))) * short
        let center = CIVector(x: window.midX, y: window.midY)
        switch shape {
        case .circle, .ellipse:
            let radius = short / 2
            let disc = CIImage.empty().applyingFilter("CIRadialGradient", parameters: [
                "inputCenter": center,
                "inputRadius0": max(0, radius - soft),
                "inputRadius1": radius,
                "inputColor0": CIColor.white,
                "inputColor1": CIColor.clear,
            ])
            guard case .ellipse = shape else { return disc }
            // A circle on the short side, stretched along the long one.
            let stretch = CGAffineTransform(translationX: window.midX, y: window.midY)
                .scaledBy(x: window.width / short, y: window.height / short)
                .translatedBy(x: -window.midX, y: -window.midY)
            return disc.transformed(by: stretch)
        case .roundedRectangle(let cornerRadius):
            // Inset by half the feather and blurred by it, so the fade ends at the edge.
            let rect = window.insetBy(dx: soft / 2, dy: soft / 2)
            let radius = CGFloat(max(0, min(cornerRadius, 0.5))) * min(rect.width, rect.height)
            let box = CIImage.empty().applyingFilter("CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: rect),
                "inputRadius": radius,
                "inputColor": CIColor.white,
            ])
            guard soft > 0 else { return box }
            return box
                .composited(over: CIImage(color: .clear))
                .applyingGaussianBlur(sigma: Double(soft) / 4)
        }
    }
}

extension VideoClip {
    /// Cuts the clip to a shape: everything outside it is transparent, so what's
    /// below shows through.
    ///
    /// ```swift
    /// VideoClip(url: face).mask(.circle)
    /// VideoClip(url: clip).mask(.roundedRectangle(cornerRadius: 0.08))
    /// VideoClip(url: clip).mask(.rectangle, feather: 0.1)   // soft edges
    /// ```
    ///
    /// The shape is fitted to the part of the clip that's on screen before any
    /// ``Transform``, so a masked picture-in-picture keeps its shape at any scale.
    /// Appends a ``ShapeMaskEffect`` to the clip's ``effects``. Added in 1.6.
    ///
    /// - Parameters:
    ///   - shape: The shape to keep.
    ///   - feather: How far the edge fades, as a fraction of the shape's shorter side.
    public func mask(_ shape: MaskShape, feather: Double = 0) -> VideoClip {
        effect(ShapeMaskEffect(shape: shape, feather: feather))
    }
}

extension ImageClip {
    /// Cuts the image to a shape: everything outside it is transparent. See
    /// ``VideoClip/mask(_:feather:)``. Added in 1.6.
    public func mask(_ shape: MaskShape, feather: Double = 0) -> ImageClip {
        effect(ShapeMaskEffect(shape: shape, feather: feather))
    }
}
