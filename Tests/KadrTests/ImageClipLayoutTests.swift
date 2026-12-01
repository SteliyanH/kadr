import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// An `ImageClip` keeps its shape. Without a background it fills the frame and its
/// edges are cropped, as a `VideoClip` is; with `.background(_:)` the whole image is
/// shown on that colour. Before 1.3.2 it was stretched to the frame's shape and the
/// background was ignored.
///
/// The image is 128×128 black with a red square over its middle half, exported into
/// a 64×128 portrait frame, so the three layouts put red in different places:
///
/// - fill: scaled to 128×128 and cropped to the middle 64 columns, so the red square
///   spans the full width between rows 32 and 96;
/// - fit: scaled to 64×64 and centred, rows 32 to 96, so red only at columns 16 to 48
///   and rows 48 to 80, with the background above and below;
/// - stretch (the old bug): 64×128, so red at columns 16 to 48 and rows 32 to 96.
struct ImageClipLayoutTests {

    private let portrait: Preset = .custom(width: 64, height: 128, frameRate: 30, codec: .h264)

    private var image: PlatformImage {
        let context = CGContext(
            data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 32, y: 32, width: 64, height: 64))
        let cgImage = context.makeImage()!
        #if canImport(AppKit)
        return NSImage(cgImage: cgImage, size: NSSize(width: 128, height: 128))
        #else
        return UIImage(cgImage: cgImage)
        #endif
    }

    private enum Colour { case red, blue, black, other }

    /// The colour at (`x`, `y`), from the top-left, half a second in.
    private func colour(in url: URL, x: Int, y: Int) async throws -> Colour {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(value: 1, timescale: 2)).image
        let context = try #require(CGContext(
            data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: frame.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let index = (y * frame.width + x) * 4
        let (r, g, b) = (pixels[index], pixels[index + 1], pixels[index + 2])
        switch (r, g, b) {
        case (150..., ..<90, ..<90): return .red
        case (..<90, ..<90, 150...): return .blue
        case (..<40, ..<40, ..<40): return .black
        default: return .other
        }
    }

    private func export(_ video: Video) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("image_layout_\(UUID().uuidString).mp4")
        return try await video.preset(portrait).export(to: url)
    }

    // MARK: - Layout

    @Test func fillsTheFrameOnItsOwn() async throws {
        let url = try await export(Video { ImageClip(image, duration: 1) })
        #expect(try await colour(in: url, x: 4, y: 64) == .red)     // stretched or fitted: black
        #expect(try await colour(in: url, x: 32, y: 16) == .black)
    }

    @Test func fillsTheFrameNextToAnotherClip() async throws {
        let url = try await export(Video { ImageClip(image, duration: 1); ImageClip(image, duration: 1) })
        #expect(try await colour(in: url, x: 4, y: 64) == .red)
    }

    @Test func backgroundFitsTheWholeImage() async throws {
        let url = try await export(Video { ImageClip(image, duration: 1).background(.blue) })
        #expect(try await colour(in: url, x: 32, y: 10) == .blue)   // above the image
        #expect(try await colour(in: url, x: 32, y: 64) == .red)    // the square's centre
        #expect(try await colour(in: url, x: 4, y: 64) == .black)   // the image's own black edge
    }

    @Test func backgroundFitsNextToAnotherClip() async throws {
        let url = try await export(Video { ImageClip(image, duration: 1).background(.blue); ImageClip(image, duration: 1) })
        #expect(try await colour(in: url, x: 32, y: 10) == .blue)
    }

    @Test func placement() {
        let frame = CGSize(width: 64, height: 128)
        let square = CGSize(width: 128, height: 128)
        #expect(ImageEncoder.placement(of: square, in: frame, fit: false) == CGRect(x: -32, y: 0, width: 128, height: 128))
        #expect(ImageEncoder.placement(of: square, in: frame, fit: true) == CGRect(x: 0, y: 32, width: 64, height: 64))
        #expect(ImageEncoder.placement(of: frame, in: frame, fit: false) == CGRect(origin: .zero, size: frame))
    }

    // MARK: - The single-image shortcut

    @Test func aLoneImageHonoursOpacity() async throws {
        let url = try await export(Video { ImageClip(image, duration: 1).opacity(0) })
        #expect(try await colour(in: url, x: 32, y: 64) == .black)
    }

    @Test func aLoneImageHonoursOpacityThroughTheExporter() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("image_layout_\(UUID().uuidString).mp4")
        for try await _ in Video { ImageClip(image, duration: 1).opacity(0) }.preset(portrait).exporter(to: url).run() {}
        #expect(try await colour(in: url, x: 32, y: 64) == .black)
    }

    @Test func shortcutOnlyWhenNothingElseChangesTheResult() {
        let clip = ImageClip(image, duration: 1)
        let music = AudioTrack(url: URL(fileURLWithPath: "/tmp/music.m4a"))
        #expect(Video { clip }.imageFastPathClip != nil)
        #expect(Video { clip.background(.blue) }.imageFastPathClip != nil)
        #expect(Video { clip.opacity(0.5) }.imageFastPathClip == nil)
        #expect(Video { clip.transform(Transform(scale: 0.5)) }.imageFastPathClip == nil)
        #expect(Video { clip.at(time: 1) }.imageFastPathClip == nil)
        #expect(Video { clip }.audio { music }.imageFastPathClip == nil)
        #expect(Video { clip }.captions([Caption(text: "Hi", timeRange: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)))]).imageFastPathClip == nil)
        #expect(Video { clip }.quality(.bitrate(1_000_000)).imageFastPathClip == nil)
    }
}
