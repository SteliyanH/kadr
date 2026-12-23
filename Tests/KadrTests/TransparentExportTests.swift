import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import SwiftUI

/// Tests for 1.6's transparent export: HEVC with alpha in a `.mov`.
struct TransparentExportTests {

    private let preset: Preset = .custom(width: 160, height: 90, frameRate: 30, codec: .h264)

    /// Green in a box in the middle of a clear frame.
    private struct Dot: RenderableClip, ClipFrameSource {
        var seconds = 1.0
        var duration: CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: .green).cropped(to: CGRect(x: 48, y: 27, width: 64, height: 36))
                .composited(over: CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 90)))
        }
    }

    private func movieURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)_\(UUID().uuidString).mov")
    }

    private func export(_ video: Video, _ name: String) async throws -> URL {
        try await video.preset(preset).transparentBackground().export(to: movieURL(name))
    }

    /// RGBA at a point given as a fraction of the frame from its top-left corner.
    private func rgba(of url: URL, at seconds: Double, _ x: CGFloat, _ y: CGFloat) async throws -> (r: Int, g: Int, b: Int, a: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let px = min(Int(x * CGFloat(image.width)), image.width - 1)
        let py = min(Int(y * CGFloat(image.height)), image.height - 1)
        // The whole frame drawn with Core Graphics, then indexed. Rendering one pixel
        // of the generator's surface-backed images, through Core Image or at an
        // offset into a 1×1 context, can return another pixel or an earlier frame.
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let i = (py * width + px) * 4
        let pixel = Array(pixels[i..<i + 4])
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]), Int(pixel[3]))
    }

    private func image(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> PlatformImage {
        let size = CGSize(width: 160, height: 90)
        let context = try #require(CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let cg = try #require(context.makeImage())
        #if canImport(UIKit)
        return PlatformImage(cgImage: cg)
        #else
        return PlatformImage(cgImage: cg, size: size)
        #endif
    }

    /// A picture with a clear border round an opaque red middle.
    private func framedRed() throws -> PlatformImage {
        let size = CGSize(width: 160, height: 90)
        let context = try #require(CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 40, y: 20, width: 80, height: 50))
        let cg = try #require(context.makeImage())
        #if canImport(UIKit)
        return PlatformImage(cgImage: cg)
        #else
        return PlatformImage(cgImage: cg, size: size)
        #endif
    }

    // MARK: -

    @Test func clearStaysClear() async throws {
        let url = try await export(Video { Dot() }, "alpha_dot")
        defer { try? FileManager.default.removeItem(at: url) }

        let corner = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        let middle = try await rgba(of: url, at: 0.5, 0.5, 0.5)
        #expect(corner.a < 10, "clear: \(corner)")
        #expect(middle.a > 245 && middle.g > 200, "opaque green: \(middle)")

        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC)
    }

    @Test func withoutItTheFrameIsOpaque() async throws {
        let url = try await Video { Dot() }.preset(preset)
            .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("opaque_\(UUID().uuidString).mp4"))
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        #expect(corner.a == 255 && corner.r < 20 && corner.g < 20, "black: \(corner)")
    }

    @Test func aTransitionStaysClear() async throws {
        let url = try await export(Video {
            Dot()
            Transition.dissolve(duration: 0.5)
            Dot()
        }, "alpha_dissolve")
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.75, 0.05, 0.05)
        #expect(corner.a < 10, "clear mid-dissolve: \(corner)")
    }

    /// A Track's transitions are drawn on a canvas of their own, clear here too.
    @Test func aTracksTransitionStaysClear() async throws {
        let url = try await export(Video {
            Track(at: 0) {
                Dot()
                Transition.dissolve(duration: 0.5)
                Dot()
            }
        }, "alpha_track_dissolve")
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.75, 0.05, 0.05)
        let middle = try await rgba(of: url, at: 0.75, 0.5, 0.5)
        #expect(corner.a < 10, "clear mid-dissolve: \(corner)")
        #expect(middle.a > 245, "opaque green mid-dissolve: \(middle)")
    }

    /// Where nothing plays, the frame is clear rather than black.
    @Test func aGapStaysClear() async throws {
        let url = try await export(Video {
            Dot()
            Track(at: 2) { Dot() }
        }, "alpha_gap")
        defer { try? FileManager.default.removeItem(at: url) }
        let duringTheGap = try await rgba(of: url, at: 1.5, 0.5, 0.5)
        let after = try await rgba(of: url, at: 2.5, 0.5, 0.5)
        #expect(duringTheGap.a < 10, "clear: \(duringTheGap)")
        #expect(after.a > 245, "the second clip plays: \(after)")
    }

    @Test func aRegionsSurroundsStayClear() async throws {
        let red = try image(1, 0, 0)
        let url = try await export(Video { ImageClip(red, duration: 1).placed(in: .leftHalf) }, "alpha_region")
        defer { try? FileManager.default.removeItem(at: url) }
        let left = try await rgba(of: url, at: 0.5, 0.25, 0.5)
        let right = try await rgba(of: url, at: 0.5, 0.75, 0.5)
        #expect(left.a > 245 && left.r > 200, "red: \(left)")
        #expect(right.a < 10, "clear: \(right)")
    }

    @Test func aTransparentImageKeepsItsTransparency() async throws {
        let picture = try framedRed()
        let url = try await export(Video { ImageClip(picture, duration: 1) }, "alpha_image")
        defer { try? FileManager.default.removeItem(at: url) }
        let edge = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        let middle = try await rgba(of: url, at: 0.5, 0.5, 0.5)
        #expect(edge.a < 10, "clear: \(edge)")
        #expect(middle.a > 245 && middle.r > 200, "red: \(middle)")
    }

    @Test func effectsKeepItClear() async throws {
        struct Brighten: VideoEffect, VideoEffectRenderer {
            func render(_ image: CIImage, context: EffectContext) -> CIImage {
                image.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.1])
            }
        }
        let url = try await export(Video { Dot() }.effect(Brighten()), "alpha_effect")
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        #expect(corner.a < 10, "clear: \(corner)")
    }

    @Test func aFileSizeTargetKeepsItClear() async throws {
        let url = try await export(Video { Dot() }.quality(.bitrate(2_000_000)), "alpha_bitrate")
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        let middle = try await rgba(of: url, at: 0.5, 0.5, 0.5)
        #expect(corner.a < 10, "clear: \(corner)")
        #expect(middle.a > 245, "opaque: \(middle)")
    }

    /// A ViewOverlay is drawn by kadr's compositor, so what it leaves clear stays so.
    @Test func aViewOverlayKeepsItClear() async throws {
        let url = try await export(Video { Dot() }.overlay(
            ViewOverlay { _ in Color(red: 0, green: 0, blue: 1).frame(width: 20, height: 20) }
                .position(.normalized(x: 0.5, y: 0.9))
        ), "alpha_view_overlay")
        defer { try? FileManager.default.removeItem(at: url) }
        let corner = try await rgba(of: url, at: 0.5, 0.05, 0.05)
        let badge = try await rgba(of: url, at: 0.5, 0.5, 0.9)
        #expect(corner.a < 10, "clear: \(corner)")
        #expect(badge.a > 245 && badge.b > 200, "blue: \(badge)")
    }

    /// Core Animation flattens the frame it draws overlays on, so a transparent video
    /// refuses them instead of coming out opaque.
    @Test func coreAnimationOverlaysAreRefused() async throws {
        await #expect(throws: KadrError.self) {
            try await Video { Dot() }.overlay(TextOverlay("Hi")).preset(preset).transparentBackground()
                .export(to: movieURL("alpha_text"))
        }
    }

    @Test func anMP4IsRefused() async throws {
        await #expect(throws: KadrError.self) {
            try await Video { Dot() }.transparentBackground()
                .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("refused.mp4"))
        }
    }
}
