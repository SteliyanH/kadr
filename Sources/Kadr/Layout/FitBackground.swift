import CoreGraphics
import CoreImage

/// What's drawn around a clip that's fitted into its frame instead of filling it.
///
/// ```swift
/// VideoClip(url: portraitClip).fit(background: .blur())
/// ```
///
/// A fitted clip keeps its whole picture, so where its shape differs from the
/// frame's (a portrait clip in a landscape video, say) bars are left at the sides.
/// ``blur(radius:)`` fills them with the clip itself, scaled up to cover the frame
/// and blurred, as phone galleries and social apps do. Added in 1.6.
public enum FitBackground: Sendable, Equatable {
    /// Nothing: the layers below show in the bars.
    case clear
    /// A solid colour.
    case color(PlatformColor)
    /// The clip scaled to cover the frame and blurred. `radius` is a fraction of the
    /// frame's shorter side; the default, `0.04`, blurs a 1080-line video by about
    /// 43 pixels.
    case blur(radius: Double = 0.04)

    /// `fitted`, a clip fitted into `frame` on a frame, cut to `frame` with the
    /// background drawn under it. Both are in Core Image coordinates.
    func draw(_ fitted: CIImage, in frame: CGRect) -> CIImage {
        let clipped = fitted.cropped(to: frame)
        switch self {
        case .clear:
            return clipped
        case .color(let color):
            return clipped.composited(over: CIImage(color: CIColor(cgColor: color.cgColor)).cropped(to: frame))
        case .blur(let radius):
            let picture = fitted.extent.intersection(frame)
            guard !picture.isEmpty, picture.width > 0, picture.height > 0 else { return clipped }
            // Scaled about the picture's centre until it covers the frame, then moved to
            // the frame's centre. Blurred at a quarter of that size, which looks the same
            // at these radii and costs a sixteenth.
            let cover = max(frame.width / picture.width, frame.height / picture.height)
            let reduction: CGFloat = 0.25
            let small = fitted.cropped(to: picture).transformed(by: CGAffineTransform(
                translationX: -picture.midX, y: -picture.midY
            ).concatenating(CGAffineTransform(scaleX: cover * reduction, y: cover * reduction)))
            let sigma = max(radius, 0) * min(frame.width, frame.height) * reduction
            let blurred = small.clampedToExtent()
                .applyingGaussianBlur(sigma: sigma)
                .cropped(to: small.extent)
            let background = blurred.transformed(by: CGAffineTransform(
                scaleX: 1 / reduction, y: 1 / reduction
            ).concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY)))
            return clipped.composited(over: background.cropped(to: frame))
        }
    }
}
