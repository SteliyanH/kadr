import Foundation
import CoreMedia

/// A run of still images, one every few seconds, written as one line in a
/// ``Video`` builder.
///
/// ```swift
/// let video = Video {
///     Slideshow(photos, every: 3)
///         .transition(.dissolve(duration: 0.5))
///         .kenBurns()
/// }
/// ```
///
/// A slideshow is not a clip of its own: the builder splices its ``clips`` into the
/// timeline in place, one ``ImageClip`` per image with a transition between each pair.
/// Clips before and after it chain on as usual.
///
/// **A new image every `interval`.** With a transition that overlaps its clips (a
/// dissolve or a slide), each image is lengthened by the transition, so the images
/// still change every `interval` and the slideshow lasts
/// `images.count × interval + transition`. A fade does not overlap, so with one the
/// slideshow lasts `images.count × interval`. Keep the transition no longer than the
/// interval.
public struct Slideshow: Sendable {

    /// The images, in the order they appear.
    public let images: [PlatformImage]

    /// How often a new image appears.
    public let interval: CMTime

    /// The transition placed between each pair of images, or `nil` for hard cuts.
    /// Set via ``transition(_:)``.
    public private(set) var transition: Transition?

    /// How far each image is pushed in or pulled back, or `nil` for still images.
    /// Set via ``kenBurns(by:)``.
    public private(set) var kenBurnsAmount: Double?

    /// The colour drawn behind images that do not fill the frame, or `nil` for black.
    /// Set via ``background(_:)``.
    public private(set) var backgroundColor: PlatformColor?

    /// A slideshow showing a new image every `interval`.
    public init(_ images: [PlatformImage], every interval: CMTime) {
        self.images = images
        self.interval = interval
        self.transition = nil
        self.kenBurnsAmount = nil
        self.backgroundColor = nil
    }

    /// A slideshow showing a new image every `interval` seconds.
    public init(_ images: [PlatformImage], every interval: TimeInterval = 3.0) {
        self.init(images, every: CMTime(seconds: interval, preferredTimescale: 600))
    }

    /// Places `transition` between each pair of images.
    public func transition(_ transition: Transition) -> Slideshow {
        var copy = self
        copy.transition = transition
        return copy
    }

    /// Moves each image slowly, alternating a push in with a pull back so the
    /// sequence does not fall into one repeated motion.
    ///
    /// - Parameter amount: How far each image scales, as a fraction. The default
    ///   pushes 12%.
    public func kenBurns(by amount: Double = 0.12) -> Slideshow {
        var copy = self
        copy.kenBurnsAmount = amount
        return copy
    }

    /// Fills the frame behind images whose shape does not match the video's.
    public func background(_ color: PlatformColor) -> Slideshow {
        var copy = self
        copy.backgroundColor = color
        return copy
    }

    /// The clips the slideshow adds to a timeline: an ``ImageClip`` per image, with
    /// the transition between each pair.
    public var clips: [any Clip] {
        let length = CMTimeAdd(interval, transition?.timelineOverlap ?? .zero)
        var clips: [any Clip] = []
        clips.reserveCapacity(images.count * 2)
        for (index, image) in images.enumerated() {
            if index > 0, let transition {
                clips.append(transition)
            }
            var clip = ImageClip(image, duration: length)
            if let backgroundColor {
                clip = clip.background(backgroundColor)
            }
            if let kenBurnsAmount {
                let move: KenBurns = index.isMultiple(of: 2)
                    ? .zoomIn(by: kenBurnsAmount)
                    : .zoomOut(by: kenBurnsAmount)
                clip = clip.kenBurns(move)
            }
            clips.append(clip)
        }
        return clips
    }
}

extension VideoBuilder {
    /// A ``Slideshow``, spliced in place as its ``Slideshow/clips``.
    public static func buildExpression(_ expression: Slideshow) -> [any Clip] {
        expression.clips
    }
}
