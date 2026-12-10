// UprightImage.swift — a PlatformImage's pixels as it's shown

import CoreGraphics
import CoreImage
import ImageIO
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension PlatformImage {
    /// The image's pixels as it's shown. A `UIImage`'s `cgImage` holds them as
    /// stored, so a photo taken in portrait, stored sideways with `.right`
    /// orientation, comes out sideways; this turns it upright first. An `NSImage`
    /// is already drawn upright. Nil when the image has no bitmap to draw.
    var uprightCGImage: CGImage? {
        #if canImport(UIKit)
        guard let stored = cgImage else { return nil }
        return stored.upright(from: CGImagePropertyOrientation(imageOrientation))
        #elseif canImport(AppKit)
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #endif
    }
}

#if canImport(UIKit)
extension CGImagePropertyOrientation {
    /// The same orientation: the two enums name the same eight cases.
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
#endif

/// Turns images upright. No working colour space, like the compositor's, so the
/// pixels are moved, not converted.
nonisolated(unsafe) private let uprightContext = CIContext(options: [
    .workingColorSpace: NSNull(),
    .cacheIntermediates: false,
])

extension CGImage {
    /// This image as one stored with `orientation` is shown: itself when that's
    /// `.up`, otherwise turned or mirrored into a new image.
    func upright(from orientation: CGImagePropertyOrientation) -> CGImage? {
        guard orientation != .up else { return self }
        let turned = CIImage(cgImage: self).oriented(orientation)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        // RGBA8 is written in an RGB space; a grey or indexed image goes to sRGB.
        let space = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? sRGB
        return uprightContext.createCGImage(turned, from: turned.extent, format: .RGBA8, colorSpace: space)
    }
}
