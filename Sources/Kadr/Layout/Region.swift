import CoreGraphics

/// A part of the video's frame, as fractions of its width and height from the top
/// left: `Region(x: 0.5, y: 0, width: 0.5, height: 1)` is the right half.
///
/// A clip placed in a region with ``VideoClip/placed(in:)`` fills it, as it would fill
/// the whole frame, and is cut off at its edges. Its ``Transform`` works inside the
/// region: `.center` is the region's centre and a scale of `0.5` makes it half the
/// region. ``Split`` and ``Grid`` place their clips in regions for you. Added in 1.6.
public struct Region: Sendable, Hashable, Codable {
    /// The left edge, from `0` (the frame's left) to `1` (its right).
    public var x: Double
    /// The top edge, from `0` (the frame's top) to `1` (its bottom).
    public var y: Double
    /// The width, as a fraction of the frame's.
    public var width: Double
    /// The height, as a fraction of the frame's.
    public var height: Double
    /// How far the region is shrunk on every side, as a fraction of the frame's
    /// shorter side, so the margin is as wide across as it is down whatever the
    /// frame's shape. `0` by default. Set via ``inset(by:)``.
    public var inset: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.inset = 0
    }

    /// The whole frame.
    public static let full = Region(x: 0, y: 0, width: 1, height: 1)
    /// The left half of the frame.
    public static let leftHalf = Region(x: 0, y: 0, width: 0.5, height: 1)
    /// The right half of the frame.
    public static let rightHalf = Region(x: 0.5, y: 0, width: 0.5, height: 1)
    /// The top half of the frame.
    public static let topHalf = Region(x: 0, y: 0, width: 1, height: 0.5)
    /// The bottom half of the frame.
    public static let bottomHalf = Region(x: 0, y: 0.5, width: 1, height: 0.5)

    /// The region shrunk by `amount` more on every side, as a fraction of the frame's
    /// shorter side: `.rightHalf.inset(by: 0.02)` leaves a margin of 2% of the
    /// frame's height around the right half of a landscape frame.
    public func inset(by amount: Double) -> Region {
        var copy = self
        copy.inset += amount
        return copy
    }

    /// The region in pixels of a `size` frame, from the top left, on whole pixels so
    /// neighbouring regions meet without a seam.
    func rect(in size: CGSize) -> CGRect {
        let margin = inset * min(size.width, size.height)
        let minX = (x * size.width + margin).rounded(), maxX = ((x + width) * size.width - margin).rounded()
        let minY = (y * size.height + margin).rounded(), maxY = ((y + height) * size.height - margin).rounded()
        // At least a pixel, so filling it never divides by zero.
        return CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }
}
