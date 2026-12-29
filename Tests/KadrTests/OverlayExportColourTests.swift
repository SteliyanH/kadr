import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// An overlay changes the pixels it covers and no others.
///
/// Through 1.6.1 the video was rendered by Core Animation along with the overlays, which
/// brightened every frame (a grey of 139 came out as 156), and turned the video solid
/// white when kadr's compositor made the frames: with a filter or an effect, say.
struct OverlayExportColourTests {

    private static let side = 480

    enum Route: String, CaseIterable { case simple, clipEffect, videoEffect, transition, effectTransition, multiTrack, compositor }

    private struct PassThrough: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage { image }
    }

    /// Draws the top input alone, and records how many it was given.
    private final class CountingCompositor: MultiInputCompositor, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: Set<Int> = []
        var inputCounts: Set<Int> { lock.withLock { seen } }

        func process(images: [CIImage], context: CompositorContext) -> CIImage {
            lock.withLock { _ = seen.insert(images.count) }
            return images.last ?? CIImage.empty()
        }
    }

    private func solid(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> PlatformImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: Self.side, height: Self.side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let image = try #require(context.makeImage())
        #if canImport(UIKit)
        return PlatformImage(cgImage: image)
        #else
        return PlatformImage(cgImage: image, size: CGSize(width: Self.side, height: Self.side))
        #endif
    }

    private func video(_ route: Route, compositor: CountingCompositor) throws -> Video {
        let grey = try solid(0.5, 0.5, 0.5)
        let video: Video
        switch route {
        case .simple:
            video = Video { ImageClip(grey, duration: 1.0) }
        case .clipEffect:
            video = Video { ImageClip(grey, duration: 1.0).effect(PassThrough()) }
        case .videoEffect:
            video = Video { ImageClip(grey, duration: 1.0) }.effect(PassThrough())
        case .transition:
            video = Video {
                ImageClip(grey, duration: 1.0)
                Transition.dissolve(duration: 0.5)
                ImageClip(grey, duration: 1.0)
            }
        case .effectTransition:
            video = Video {
                ImageClip(grey, duration: 1.0).effect(PassThrough())
                Transition.dissolve(duration: 0.5)
                ImageClip(grey, duration: 1.0)
            }
        case .multiTrack:
            video = Video {
                ImageClip(grey, duration: 1.0)
                Track(at: 0) { ImageClip(grey, duration: 1.0) }
            }
        case .compositor:
            video = Video {
                ImageClip(grey, duration: 1.0)
                Track(at: 0) { ImageClip(grey, duration: 1.0) }
            }.compositor(compositor)
        }
        return video.preset(.custom(width: Self.side, height: Self.side, frameRate: 30, codec: .h264))
    }

    /// The colours, in sRGB, at `points` of the exported frame at 0.25 s: fractions of
    /// the frame from its top left.
    private func colours(of video: Video, at points: [CGPoint]) async throws -> [[Int]] {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("overlay_colour_\(UUID().uuidString)").appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await video.export(to: url)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (frame, _) = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try points.map { point in
            let pixel = try #require(frame.cropping(to: CGRect(
                x: Int(point.x * CGFloat(frame.width)), y: Int(point.y * CGFloat(frame.height)), width: 1, height: 1
            )))
            var bytes = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return bytes.prefix(3).map(Int.init)
        }
    }

    private func near(_ a: [Int], _ b: [Int], within tolerance: Int = 4) -> Bool {
        zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    @Test(
        .disabled(if: TestEnvironment.overlayExportsUnsupported, TestEnvironment.overlayExportsUnsupportedReason),
        arguments: Route.allCases
    )
    func overlaysLeaveTheRestOfTheFrameAlone(route: Route) async throws {
        let compositor = CountingCompositor()
        let plain = try video(route, compositor: compositor)
        let quarter = Size.pixels(width: 120, height: 120)
        let overlaid = plain
            .overlay(ImageOverlay(try solid(1, 0, 0)).position(.topLeft).size(quarter))
            .overlay(ImageOverlay(try solid(1, 1, 1)).position(.center).size(quarter).opacity(0.5))

        let clear = CGPoint(x: 0.85, y: 0.85), corner = CGPoint(x: 0.08, y: 0.08), centre = CGPoint(x: 0.5, y: 0.5)
        let before = try await colours(of: plain, at: [clear])[0]
        let after = try await colours(of: overlaid, at: [clear, corner, centre])

        #expect(near(after[0], before), "uncovered: \(after[0]), without overlays \(before)")
        #expect(near(after[1], [255, 0, 0], within: 12), "opaque red overlay: \(after[1])")
        let half = before.map { ($0 + 255) / 2 }
        #expect(near(after[2], half, within: 6), "half-white overlay: \(after[2]), expected \(half)")
        // The overlays are a track to AVFoundation, but not to the video's compositor.
        if route == .compositor { #expect(compositor.inputCounts == [2]) }
    }
}
