import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// A colour comes out the same whatever the video's size.
///
/// The movies kadr encodes from stills had no colour description, so AVFoundation read a
/// small one as Rec. 601 and a large one as Rec. 709: a red still was a different red at
/// 480×480 than at 640×640.
struct StillColourTests {

    enum Route: String, CaseIterable { case still, effect, bitrate, transition, codeDrawnBitrate }

    private static let red: (CGFloat, CGFloat, CGFloat) = (0.8, 0.2, 0.2)

    private struct PassThrough: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage { image }
    }

    private struct CodeDrawn: RenderableClip, ClipFrameSource {
        var duration: CMTime { CMTime(value: 18, timescale: 30) }
        var clipID: ClipID? { nil }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: CIColor(red: red.0, green: red.1, blue: red.2))
                .cropped(to: CGRect(origin: .zero, size: context.renderSize))
        }
    }

    private func still(side: Int) throws -> ImageClip {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: Self.red.0, green: Self.red.1, blue: Self.red.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let image = try #require(context.makeImage())
        #if canImport(UIKit)
        return ImageClip(PlatformImage(cgImage: image), duration: 0.6)
        #else
        return ImageClip(PlatformImage(cgImage: image, size: CGSize(width: side, height: side)), duration: 0.6)
        #endif
    }

    /// The colour, in sRGB, that `route` exports the red as, in a square of `side` pixels.
    private func colour(_ route: Route, side: Int) async throws -> [Int] {
        let clip = try still(side: side)
        let video: Video
        switch route {
        case .still: video = Video { clip }
        case .effect: video = Video { clip }.effect(PassThrough())
        case .bitrate: video = Video { clip }.quality(.bitrate(3_000_000))
        case .transition: video = Video { clip; Transition.dissolve(duration: 0.2); clip }
        case .codeDrawnBitrate: video = Video { CodeDrawn() }.quality(.bitrate(3_000_000))
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("still_colour_\(UUID().uuidString)").appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await video.preset(.custom(width: side, height: side, frameRate: 30, codec: .h264)).export(to: url)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (frame, _) = try await generator.image(at: CMTime(value: 5, timescale: 30))
        let pixel = try #require(frame.cropping(to: CGRect(x: side / 2, y: side / 2, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return bytes.prefix(3).map(Int.init)
    }

    @Test(arguments: Route.allCases)
    func sizeDoesNotChangeTheColour(route: Route) async throws {
        let small = try await colour(route, side: 480)
        let large = try await colour(route, side: 640)
        #expect(zip(small, large).allSatisfy { abs($0 - $1) <= 4 }, "480: \(small), 640: \(large)")
    }
}
