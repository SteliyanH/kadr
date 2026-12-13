import CoreImage
import Foundation

/// How a clip's colours mix with what's drawn below it: the clips and Tracks declared
/// before it that play at the same time.
///
/// ```swift
/// Video {
///     VideoClip(url: city).trimmed(to: 0...6)
///     VideoClip(url: lightLeak).trimmed(to: 0...6)
///         .at(time: 0)
///         .blendMode(.screen)              // the leak only brightens
/// }
/// ```
///
/// Set with ``VideoClip/blendMode(_:)``, ``ImageClip/blendMode(_:)`` or
/// ``Track/blendMode(_:)``. The modes are the ones in design tools, and work the same
/// way. A clip with no layer below it mixes with nothing, so the mode doesn't change it.
///
/// A ``MultiInputCompositor`` on the video replaces kadr's blending, so it ignores
/// blend modes. Added in 1.6.
public enum BlendMode: String, Sendable, Equatable, Codable, CaseIterable {
    /// Drawn over what's below. The default.
    case normal
    /// Multiplies the colours: the result is never lighter. White leaves what's below
    /// unchanged, so a black-on-white clip darkens only where it's black.
    case multiply
    /// The inverse of multiply: the result is never darker. Black leaves what's below
    /// unchanged, so light leaks, flares and fire shot on black add only their light.
    case screen
    /// Multiply in the shadows, screen in the highlights of what's below.
    case overlay
    /// A gentler overlay.
    case softLight
    /// Overlay with the layers swapped: the clip's own contrast decides.
    case hardLight
    /// The darker of the two, per channel.
    case darken
    /// The lighter of the two, per channel.
    case lighten
    /// Brightens what's below to reflect the clip.
    case colorDodge
    /// Darkens what's below to reflect the clip.
    case colorBurn
    /// The difference between the two.
    case difference
    /// Like difference, with less contrast.
    case exclusion
    /// The clip's hue with the saturation and luminosity below.
    case hue
    /// The clip's saturation with the hue and luminosity below.
    case saturation
    /// The clip's hue and saturation with the luminosity below.
    case color
    /// The clip's luminosity with the hue and saturation below.
    case luminosity
    /// The two added together: brighter than screen.
    case add

    /// The Core Image filter that draws an image over a background in this mode.
    var filterName: String {
        switch self {
        case .normal: "CISourceOverCompositing"
        case .multiply: "CIMultiplyBlendMode"
        case .screen: "CIScreenBlendMode"
        case .overlay: "CIOverlayBlendMode"
        case .softLight: "CISoftLightBlendMode"
        case .hardLight: "CIHardLightBlendMode"
        case .darken: "CIDarkenBlendMode"
        case .lighten: "CILightenBlendMode"
        case .colorDodge: "CIColorDodgeBlendMode"
        case .colorBurn: "CIColorBurnBlendMode"
        case .difference: "CIDifferenceBlendMode"
        case .exclusion: "CIExclusionBlendMode"
        case .hue: "CIHueBlendMode"
        case .saturation: "CISaturationBlendMode"
        case .color: "CIColorBlendMode"
        case .luminosity: "CILuminosityBlendMode"
        case .add: "CIAdditionCompositing"
        }
    }

    /// `image` drawn over `background` in this mode.
    func draw(_ image: CIImage, over background: CIImage) -> CIImage {
        image.applyingFilter(filterName, parameters: [kCIInputBackgroundImageKey: background])
    }
}
