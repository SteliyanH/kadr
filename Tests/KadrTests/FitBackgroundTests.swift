import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia

/// Tests for 1.6's fitted clips: `fit(background:)` and ``FitBackground``.
struct FitBackgroundTests {

    private let preset: Preset = .custom(width: 320, height: 180, frameRate: 30, codec: .h264)
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])
    private let red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 1)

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

    /// A portrait picture: 90×160, all green.
    private func portrait() throws -> PlatformImage {
        try stripes([(0, 1, 0)], size: CGSize(width: 90, height: 160))
    }

    // MARK: - Layout

    @Test func aspectFitScalesToTheShorterFit() throws {
        let fit = try #require(OrientationSchedule.aspectFit(CGSize(width: 90, height: 160), into: CGSize(width: 320, height: 180)))
        let rect = CGRect(x: 0, y: 0, width: 90, height: 160).applying(fit)
        #expect(abs(rect.height - 180) < 0.01)
        #expect(abs(rect.midX - 160) < 0.01 && abs(rect.midY - 90) < 0.01)
    }

    @Test func fitModifiers() throws {
        let video = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov")).fit(background: .blur()).opacity(0.5)
        #expect(video.fitBackground == .blur(radius: 0.04))
        #expect(video.fill().fitBackground == nil)
        let image = try ImageClip(portrait(), duration: 1).fit().placed(in: .leftHalf)
        #expect(image.fitBackground == .clear && image.region == .leftHalf)
        let track = Track { video }.fit(background: .color(red)).opacity(0.5)
        #expect(track.fitBackground == .color(red))
        #expect(CompositionBuilder.route(for: [image], multiInputCompositor: nil) == .multiTrack(inCompositor: true))
    }

    // MARK: - Export

    private func export(_ video: Video, _ name: String) async throws -> URL {
        try await video.preset(preset).export(to: outputURL(name))
    }

    /// A portrait picture in a landscape frame shows whole, with the colour in the bars.
    @Test func fitWithAColourFillsTheBars() async throws {
        let picture = try portrait()
        let url = try await export(Video { ImageClip(picture, duration: 1).fit(background: .color(red)) }, "fit_color")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.5)))
        // Filled, the picture's top would be cropped: fitted, it reaches the top.
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.03)))
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.1, 0.5)), "left bar")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.9, 0.5)), "right bar")
    }

    @Test func fitWithoutABackgroundShowsWhatIsBelow() async throws {
        let picture = try portrait(), white = try solid(1, 1, 1)
        let url = try await export(Video {
            ImageClip(white, duration: 1)
            ImageClip(picture, duration: 1).at(time: 0).fit()
        }, "fit_clear")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.5)))
        #expect(isWhite(try await rgb(of: url, at: 0.5, 0.1, 0.5)), "left bar")
    }

    /// The blurred background is the picture itself, scaled up: green in the bars,
    /// where a plain fit would leave black.
    @Test func fitWithABlurFillsTheBarsWithThePicture() async throws {
        let picture = try portrait()
        let url = try await export(Video { ImageClip(picture, duration: 1).fit(background: .blur()) }, "fit_blur")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.5)))
        for x in [0.03, 0.15, 0.85, 0.97] {
            let bar = try await rgb(of: url, at: 0.5, x, 0.5)
            #expect(bar.g > 150 && bar.r < 60 && bar.b < 60, "bar at \(x): \(bar)")
        }
    }

    /// Fitted into a region: the picture and its bars stay in the region.
    @Test func fitInARegion() async throws {
        let picture = try portrait(), white = try solid(1, 1, 1)
        let url = try await export(Video {
            ImageClip(white, duration: 1)
            ImageClip(picture, duration: 1).at(time: 0).placed(in: .rightHalf).fit(background: .color(red))
        }, "fit_region")
        defer { try? FileManager.default.removeItem(at: url) }

        // 101 px wide, centred on x = 240 in the 160×180 right half.
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.5)))
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.53, 0.5)), "the region's left bar")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.97, 0.5)), "the region's right bar")
        #expect(isWhite(try await rgb(of: url, at: 0.5, 0.25, 0.5)), "the other half")
    }

    /// An effect on a fitted clip sees the picture as its frame: an ellipse touches
    /// the picture's top, not the frame's shape cut out of it.
    @Test func aShapeMaskFitsTheFittedPicture() async throws {
        let picture = try portrait()
        let url = try await export(Video {
            ImageClip(picture, duration: 1).fit(background: .color(red)).mask(.ellipse)
        }, "fit_mask")
        defer { try? FileManager.default.removeItem(at: url) }

        // The picture spans x 109...211 and the full height.
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.5)))
        // 18 px down, the ellipse is about 60 px wide. Fitted to the frame's shape
        // instead, it would only span y 65...115.
        let top = try await rgb(of: url, at: 0.5, 0.5, 0.1)
        #expect(isGreen(top), "near the ellipse's top: \(top)")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.36, 0.04)), "the picture's top-left corner")
    }

    /// A portrait video, not just an image, fits whole.
    @Test func aPortraitVideoFits() async throws {
        let picture = try portrait()
        let source = try await Video { ImageClip(picture, duration: 1) }
            .preset(.custom(width: 90, height: 160, frameRate: 30, codec: .h264))
            .export(to: outputURL("fit_source"))
        defer { try? FileManager.default.removeItem(at: source) }
        let url = try await export(Video { VideoClip(url: source).fit(background: .color(red)) }, "fit_video")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.5, 0.03)), "the picture's top")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.1, 0.5)), "left bar")
    }

    /// A Track's fit applies to its clips, inside a run with transitions too.
    @Test(arguments: [false, true])
    func trackFitAppliesToItsClips(withTransition: Bool) async throws {
        let picture = try portrait()
        let url = try await export(Video {
            if withTransition {
                Track(at: 0) {
                    ImageClip(picture, duration: 1.25)
                    Transition.dissolve(duration: 0.5)
                    ImageClip(picture, duration: 1.25)
                }
                .fit(background: .color(red))
            } else {
                Track(at: 0) { ImageClip(picture, duration: 2) }.fit(background: .color(red))
            }
        }, "fit_track")
        defer { try? FileManager.default.removeItem(at: url) }

        for time in [0.3, 1.7] {
            #expect(isGreen(try await rgb(of: url, at: time, 0.5, 0.03)), "picture top at \(time)")
            #expect(isRed(try await rgb(of: url, at: time, 0.1, 0.5)), "bar at \(time)")
        }
    }
}
