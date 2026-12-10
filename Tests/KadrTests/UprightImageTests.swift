import Testing
import CoreGraphics
import ImageIO
@testable import Kadr

/// A stored image turned upright for its orientation, as a photo's EXIF says to
/// show it. UIKit hands kadr the stored pixels and the orientation apart; this is
/// the half that runs on every platform.
struct UprightImageTests {

    /// 3×2, red in the stored top-left corner, black elsewhere.
    private func marked() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 1, width: 1, height: 1))   // CG's origin is bottom-left
        return try #require(context.makeImage())
    }

    /// Where the red pixel is, from the top-left.
    private func red(in image: CGImage) throws -> (x: Int, y: Int) {
        let width = image.width, height = image.height
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4] > 200 {
                return (x, y)
            }
        }
        Issue.record("no red pixel")
        return (-1, -1)
    }

    @Test func upIsTheSameImage() throws {
        let image = try marked()
        #expect(image.upright(from: .up) === image)
    }

    @Test(arguments: [
        // orientation, upright size, where the stored top-left corner is shown
        (CGImagePropertyOrientation.upMirrored, 3, 2, 2, 0),
        (.down, 3, 2, 2, 1),
        (.downMirrored, 3, 2, 0, 1),
        (.leftMirrored, 2, 3, 0, 0),
        (.right, 2, 3, 1, 0),
        (.rightMirrored, 2, 3, 1, 2),
        (.left, 2, 3, 0, 2),
    ])
    func turnedForItsOrientation(
        _ orientation: CGImagePropertyOrientation, width: Int, height: Int, x: Int, y: Int
    ) throws {
        let upright = try #require(try marked().upright(from: orientation))
        #expect(upright.width == width && upright.height == height)
        let corner = try red(in: upright)
        #expect(corner.x == x && corner.y == y)
    }

    @Test func aGreyImageTurnsInSRGB() throws {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let grey = try #require(context.makeImage())
        let upright = try #require(grey.upright(from: .right))
        #expect(upright.width == 2 && upright.height == 4)
        #expect(upright.colorSpace?.model == .rgb)
    }
}
