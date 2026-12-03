import CoreImage
import Foundation

/// Crops a clip to a region, then scales the region back up to fill the frame.
/// ``VideoClip/crop(at:size:anchor:)`` adds one.
///
/// Public and `Codable` since 1.5, so a saved project keeps a clip's crop. Before,
/// it was an anonymous compositor that couldn't be read back.
public struct CropEffect: IdentifiedEffect, VideoEffectRenderer, Equatable {
    public static let typeID: EffectTypeID = "kadr.crop"

    /// Where the region is, in the clip's frame.
    public var position: Position
    /// How big the region is.
    public var size: Size
    /// The point of the region that ``position`` places.
    public var anchor: Anchor

    public init(position: Position, size: Size, anchor: Anchor = .center) {
        self.position = position
        self.size = size
        self.anchor = anchor
    }

    public func render(_ image: CIImage, context: EffectContext) -> CIImage {
        CropCompositor(position: position, size: size, anchor: anchor)
            .process(image: image, context: CompositorContext(time: context.compositionTime, renderSize: context.renderSize))
    }
}

/// Masks a clip with an image's alpha: where the mask is opaque the clip shows, where
/// it's transparent the clip is transparent. ``VideoClip/mask(_:)-(CIImage)`` adds one.
///
/// Public since 1.5, so a saved project can keep a clip's mask. It isn't `Codable`,
/// because it holds an image; kadr-persistence stores the image in its image store.
public struct MaskEffect: VideoEffect, VideoEffectRenderer {
    public static let typeID: EffectTypeID = "kadr.mask"

    /// The mask, stretched to each frame's size.
    public let mask: CIImage

    public init(mask: CIImage) {
        self.mask = mask
    }

    public func render(_ image: CIImage, context: EffectContext) -> CIImage {
        MaskCompositor(mask: mask)
            .process(image: image, context: CompositorContext(time: context.compositionTime, renderSize: context.renderSize))
    }
}
