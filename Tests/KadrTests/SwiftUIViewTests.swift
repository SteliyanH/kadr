import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import SwiftUI

/// Tests for 1.6's SwiftUI views: ``ViewClip``, ``ViewOverlay`` and ``ViewContext``.
struct SwiftUIViewTests {

    private let preset: Preset = .custom(width: 320, height: 180, frameRate: 30, codec: .h264)
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    // MARK: - Helpers

    /// An image of `size` in vertical stripes of `colors`, left to right.
    private func stripes(_ colors: [(CGFloat, CGFloat, CGFloat)], size: CGSize = CGSize(width: 320, height: 180)) throws -> PlatformImage {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw KadrError.unsupportedFormat("Could not create a bitmap context") }
        let width = size.width / CGFloat(colors.count)
        for (index, color) in colors.enumerated() {
            context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: CGFloat(index) * width, y: 0, width: width, height: size.height))
        }
        guard let cg = context.makeImage() else { throw KadrError.unsupportedFormat("Could not render the test image") }
        #if canImport(UIKit)
        return PlatformImage(cgImage: cg)
        #else
        return PlatformImage(cgImage: cg, size: size)
        #endif
    }

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> PlatformImage {
        try stripes([(r, g, b)])
    }

    /// RGB of an exported frame at `seconds`, at `point` given as a fraction of the
    /// frame from its top-left corner.
    private func rgb(of url: URL, at seconds: Double, _ x: CGFloat, _ y: CGFloat) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        let px = min(Int(x * CGFloat(image.width)), image.width - 1)
        let py = min(Int(y * CGFloat(image.height)), image.height - 1)
        var pixel = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: px, y: image.height - 1 - py, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func outputURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString)")
            .appendingPathExtension("mp4")
    }

    private func isRed(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.r > 200 && c.g < 60 && c.b < 60 }
    private func isGreen(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.g > 200 && c.r < 60 && c.b < 60 }
    private func isBlue(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.b > 200 && c.r < 60 && c.g < 60 }
    private func isWhite(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.r > 200 && c.g > 200 && c.b > 200 }

    // SwiftUI's named colours aren't pure: `.red` is (255, 59, 48). These are.
    private let pureRed = Color(red: 1, green: 0, blue: 0)
    private let pureGreen = Color(red: 0, green: 1, blue: 0)
    private let pureBlue = Color(red: 0, green: 0, blue: 1)

    private func export(_ video: Video, _ name: String) async throws -> URL {
        try await video.preset(preset).export(to: outputURL(name))
    }

    // MARK: - Context

    @Test func progressRunsFromZeroToOne() {
        let size = CGSize(width: 10, height: 10)
        #expect(ViewContext(time: 1, duration: 4, frame: 30, size: size).progress == 0.25)
        #expect(ViewContext(time: 5, duration: 4, frame: 150, size: size).progress == 1)
        #expect(ViewContext(time: 1, duration: 0, frame: 30, size: size).progress == 0)
    }

    @Test func aFrameIsDrawnOnce() {
        final class Count: @unchecked Sendable { var value = 0 }
        let count = Count()
        let renderer = ViewFrameRenderer(frameRate: 30) { _ in
            count.value += 1
            return AnyView(Color.green)
        }
        let size = CGSize(width: 8, height: 8)
        _ = renderer.image(at: 0.0, duration: 1, size: size)
        _ = renderer.image(at: 0.01, duration: 1, size: size)    // the same frame
        _ = renderer.image(at: 0.04, duration: 1, size: size)    // the next
        #expect(count.value == 2)
    }

    // MARK: - ViewClip

    /// A SwiftUI colour comes out as the same colour: mid-grey is mid-grey, not darker.
    @Test func coloursComeOutUnchanged() async throws {
        let url = try await export(Video {
            ViewClip(duration: 1) { _ in Color(red: 0.5, green: 0.5, blue: 0.5) }
        }, "view_grey")
        defer { try? FileManager.default.removeItem(at: url) }

        let grey = try await rgb(of: url, at: 0.5, 0.5, 0.5)
        for channel in [grey.r, grey.g, grey.b] {
            #expect(abs(channel - 128) < 12, "\(grey)")
        }
    }

    /// The view is drawn per frame from its context.
    @Test func theViewFollowsTheTime() async throws {
        let url = try await export(Video {
            ViewClip(duration: 2) { [pureRed, pureBlue] context in
                context.progress < 0.5 ? pureRed : pureBlue
            }
        }, "view_time")
        defer { try? FileManager.default.removeItem(at: url) }

        let c1 = try await rgb(of: url, at: 0.5, 0.5, 0.5)
        #expect(isRed(c1), "\(c1)")
        let c2 = try await rgb(of: url, at: 1.5, 0.5, 0.5)
        #expect(isBlue(c2), "\(c2)")
    }

    /// Where the view draws nothing, the layers below show.
    @Test func whatTheViewLeavesClearShowsThrough() async throws {
        let red = try solid(1, 0, 0)
        let url = try await export(Video {
            ImageClip(red, duration: 1)
            ViewClip(duration: 1) { [pureGreen] _ in
                pureGreen.frame(width: 60, height: 60)
            }
            .at(time: 0)
        }, "view_clear")
        defer { try? FileManager.default.removeItem(at: url) }

        let c3 = try await rgb(of: url, at: 0.5, 0.5, 0.5)
        #expect(isGreen(c3), "\(c3)")
        let c4 = try await rgb(of: url, at: 0.5, 0.05, 0.05)
        #expect(isRed(c4), "\(c4)")
    }

    /// In a region, the view is laid out at the region's size.
    @Test func inARegionTheViewIsLaidOutAtTheRegionsSize() async throws {
        let white = try solid(1, 1, 1)
        let url = try await export(Video {
            ImageClip(white, duration: 1)
            ViewClip(duration: 1) { [pureGreen, pureRed] context in
                context.size == CGSize(width: 160, height: 180) ? pureGreen : pureRed
            }
            .at(time: 0)
            .placed(in: .rightHalf)
        }, "view_region")
        defer { try? FileManager.default.removeItem(at: url) }

        let c5 = try await rgb(of: url, at: 0.5, 0.75, 0.5)
        #expect(isGreen(c5), "\(c5)")
        let c6 = try await rgb(of: url, at: 0.5, 0.25, 0.5)
        #expect(isWhite(c6), "\(c6)")
    }

    // MARK: - ViewOverlay

    /// The overlay is drawn at its own size, where it's placed.
    @Test func anOverlaySitsWhereItIsPlaced() async throws {
        let white = try solid(1, 1, 1)
        let url = try await export(Video {
            ImageClip(white, duration: 1)
        }
        .overlay(
            ViewOverlay { [pureGreen] _ in pureGreen.frame(width: 40, height: 40) }
                .position(.normalized(x: 0, y: 0))
                .anchor(.topLeft)
        ), "view_overlay")
        defer { try? FileManager.default.removeItem(at: url) }

        let c7 = try await rgb(of: url, at: 0.5, 0.05, 0.1)
        #expect(isGreen(c7), "inside the 40 px square: \(c7)")
        let c8 = try await rgb(of: url, at: 0.5, 0.5, 0.5)
        #expect(isWhite(c8), "\(c8)")
    }

    /// An overlay's time counts from when it appears.
    @Test func anOverlayCountsFromWhenItAppears() async throws {
        let white = try solid(1, 1, 1)
        let url = try await export(Video {
            ImageClip(white, duration: 3)
        }
        .overlay(
            ViewOverlay { [pureRed, pureBlue] context in context.time < 0.5 ? pureRed : pureBlue }
                .size(.normalized(width: 1, height: 1))
                .visible(during: 1...2)
        ), "view_overlay_time")
        defer { try? FileManager.default.removeItem(at: url) }

        let c9 = try await rgb(of: url, at: 0.5, 0.5, 0.5)
        #expect(isWhite(c9), "before it appears: \(c9)")
        let c10 = try await rgb(of: url, at: 1.25, 0.5, 0.5)
        #expect(isRed(c10), "a quarter second in: \(c10)")
        let c11 = try await rgb(of: url, at: 1.75, 0.5, 0.5)
        #expect(isBlue(c11), "three quarters in: \(c11)")
    }
}
