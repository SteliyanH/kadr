import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia

/// Tests for the 1.6 regions: ``Region``, `placed(in:)`, ``Split`` and ``Grid``.
struct RegionLayoutTests {

    /// Landscape, so a half is portrait and filling it crops the sides.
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

    // MARK: - Region

    @Test func regionResolvesToWholePixels() {
        let size = CGSize(width: 320, height: 180)
        #expect(Region.rightHalf.rect(in: size) == CGRect(x: 160, y: 0, width: 160, height: 180))
        #expect(Region.bottomHalf.rect(in: size) == CGRect(x: 0, y: 90, width: 320, height: 90))
        // A third of 320 isn't whole: neighbours still meet.
        let thirds = (0..<3).map { Region(x: Double($0) / 3, y: 0, width: 1.0 / 3, height: 1).rect(in: size) }
        #expect(thirds[0].maxX == thirds[1].minX && thirds[1].maxX == thirds[2].minX)
        #expect(thirds[2].maxX == 320)
    }

    @Test func insetIsAFractionOfTheShorterSide() {
        let rect = Region.full.inset(by: 0.1).rect(in: CGSize(width: 320, height: 180))
        #expect(rect == CGRect(x: 18, y: 18, width: 284, height: 144))
        #expect(Region.full.inset(by: 0.1).inset(by: 0.1).inset == 0.2)
    }

    @Test func aRegionIsNeverEmpty() {
        let rect = Region.full.inset(by: 0.6).rect(in: CGSize(width: 320, height: 180))
        #expect(rect.width >= 1 && rect.height >= 1)
    }

    @Test func regionSavesAndOpens() throws {
        let region = Region(x: 0.25, y: 0.1, width: 0.5, height: 0.8).inset(by: 0.02)
        let decoded = try JSONDecoder().decode(Region.self, from: JSONEncoder().encode(region))
        #expect(decoded == region)
    }

    // MARK: - Modifiers

    @Test func placedInSurvivesOtherModifiers() throws {
        let video = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
            .placed(in: .leftHalf).opacity(0.5).blendMode(.screen)
        #expect(video.region == .leftHalf)
        let image = try ImageClip(solid(1, 0, 0), duration: 1)
            .placed(in: .topHalf).transform(Transform(scale: 0.5))
        #expect(image.region == .topHalf)
        let track = Track { video }.placed(in: .rightHalf).opacity(0.5).effect(ShapeMaskEffect(shape: .circle)).blendMode(.screen)
        #expect(track.region == .rightHalf)
        #expect(track.blendMode == .screen && track.opacityFactor == 0.5 && track.effects.count == 1)
        #expect((track as any Clip).region == .rightHalf)
    }

    @Test func regionsRouteThroughTheCompositor() throws {
        let image = try ImageClip(solid(1, 0, 0), duration: 1)
        #expect(CompositionBuilder.route(for: [image], multiInputCompositor: nil) == .simple)
        #expect(CompositionBuilder.route(for: [image.placed(in: .leftHalf)], multiInputCompositor: nil)
            == .multiTrack(inCompositor: true))
        #expect(CompositionBuilder.route(for: [Track { image }.placed(in: .leftHalf)], multiInputCompositor: nil)
            == .multiTrack(inCompositor: true))
    }

    // MARK: - Split and Grid

    @Test func splitSharesTheFrame() {
        let clip = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        let split = Split(.horizontal) { clip; clip }
        #expect(split.regions == [.leftHalf, .rightHalf])
        let weighted = Split(.vertical) { clip; Transition.dissolve(duration: 1); clip }.sizes(3, 1)
        #expect(weighted.panes.count == 2)
        #expect(weighted.regions == [
            Region(x: 0, y: 0, width: 1, height: 0.75),
            Region(x: 0, y: 0.75, width: 1, height: 0.25),
        ])
        let spaced = Split { clip; clip }.spacing(0.04)
        #expect(spaced.regions == [Region.leftHalf.inset(by: 0.02), Region.rightHalf.inset(by: 0.02)])
    }

    @Test func splitPanesAreTracksInTheirRegions() {
        let clip = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        let video = Video {
            clip
            Split(at: 2) {
                clip
                Track(at: 1) { clip; clip }.opacity(0.5)
            }
        }
        #expect(video.clips.count == 3)
        let first = video.clips[1] as? Track, second = video.clips[2] as? Track
        #expect(first?.region == .leftHalf && first?.startTime == CMTime(seconds: 2, preferredTimescale: 600))
        #expect(second?.region == .rightHalf && second?.opacityFactor == 0.5 && second?.clips.count == 2)
        #expect(second?.startTime == CMTime(seconds: 3, preferredTimescale: 600))
    }

    @Test func gridFillsRowByRow() {
        let clip = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        let grid = Grid(columns: 2) { clip; clip; clip }
        #expect(grid.rows == 2)
        #expect(grid.regions == [
            Region(x: 0, y: 0, width: 0.5, height: 0.5),
            Region(x: 0.5, y: 0, width: 0.5, height: 0.5),
            Region(x: 0, y: 0.5, width: 0.5, height: 0.5),
        ])
        #expect(Grid(columns: 0) { clip }.columns == 1)
    }

    // MARK: - Export

    /// A clip in a portrait half of a landscape frame fills it, centred, and is cut
    /// off at the half's edge: what would spill into the other half doesn't.
    @Test func aClipFillsItsRegionAndIsCutOff() async throws {
        let background = try solid(1, 1, 1)
        // Red, green, blue thirds. Filling the 160×180 left half keeps it at full
        // size, centred on x = 80: image columns 80...240 show.
        let striped = try stripes([(1, 0, 0), (0, 1, 0), (0, 0, 1)])
        let url = try await Video {
            ImageClip(background, duration: 1)
            ImageClip(striped, duration: 1).at(time: 0).placed(in: .leftHalf)
        }
        .preset(preset)
        .export(to: outputURL("region_fill"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isRed(try await rgb(of: url, at: 0.5, 0.05, 0.5)), "left edge shows image column 96")
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.25, 0.5)), "middle of the half")
        // Unclipped, image column 250 (blue) would be here.
        let spill = try await rgb(of: url, at: 0.5, 0.55, 0.5)
        #expect(isWhite(spill), "right of the half shows the background: \(spill)")
    }

    /// A transform works inside the region: half the scale is half the region,
    /// centred in it.
    @Test func transformWorksInsideTheRegion() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).placed(in: .rightHalf).transform(Transform(scale: 0.5))
        }
        .preset(preset)
        .export(to: outputURL("region_transform"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.5)), "the region's centre")
        // Filling the half, the image is as wide as the half; at half the scale it's
        // as wide and half as tall.
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.55, 0.5)), "as wide as the region")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.75, 0.9)), "below the half-size clip")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.75, 0.1)), "above the half-size clip")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.25, 0.5)), "the other half")
    }

    /// Two panes side by side with a gap between them, over the main timeline.
    @Test func splitPlaysPanesSideBySide() async throws {
        let white = try solid(1, 1, 1), red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(white, duration: 1)
            Split {
                ImageClip(red, duration: 1)
                ImageClip(green, duration: 1)
            }
            .spacing(0.1)
        }
        .preset(preset)
        .export(to: outputURL("split"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isRed(try await rgb(of: url, at: 0.5, 0.25, 0.5)))
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.5)))
        // The gap is 18 px (0.1 × 180) around x = 160, and 9 px at the edges.
        #expect(isWhite(try await rgb(of: url, at: 0.5, 0.5, 0.5)), "the gap")
        #expect(isWhite(try await rgb(of: url, at: 0.5, 0.25, 0.02)), "the top margin")
    }

    @Test func gridPlaysCellsInReadingOrder() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0), blue = try solid(0, 0, 1), white = try solid(1, 1, 1)
        let url = try await Video {
            Grid(columns: 2) {
                ImageClip(red, duration: 1)
                ImageClip(green, duration: 1)
                ImageClip(blue, duration: 1)
                ImageClip(white, duration: 1)
            }
        }
        .preset(preset)
        .export(to: outputURL("grid"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isRed(try await rgb(of: url, at: 0.5, 0.25, 0.25)))
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.25)))
        #expect(isBlue(try await rgb(of: url, at: 0.5, 0.25, 0.75)))
        #expect(isWhite(try await rgb(of: url, at: 0.5, 0.75, 0.75)))
    }

    /// A clip that overflows its region slides away within it: the part cut off at the
    /// sides doesn't come into view over the next clip.
    @Test func aSlideInARegionShowsOnlyWhatTheRegionDid() async throws {
        let red = try solid(1, 0, 0), white = try solid(1, 1, 1), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1.5)
            Track(at: 0) {
                ImageClip(white, duration: 1)
                Transition.slide(direction: .fromRight, duration: 0.4)
                ImageClip(green, duration: 1)
            }
            .placed(in: .leftHalf)
        }
        .preset(preset)
        .export(to: outputURL("region_slide"))
        defer { try? FileManager.default.removeItem(at: url) }

        // A quarter of the way through, a quarter of the next clip is in view.
        let next = try await rgb(of: url, at: 0.7, 0.45, 0.5)
        #expect(isGreen(next), "\(next)")
        #expect(isWhite(try await rgb(of: url, at: 0.7, 0.2, 0.5)))
        #expect(isRed(try await rgb(of: url, at: 0.7, 0.6, 0.5)))
    }

    /// A Track with a transition, placed in a region, draws inside it only, over what's
    /// below, and before and after the transition.
    @Test func aTrackWithATransitionStaysInItsRegion() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 2)
            Track(at: 0) {
                ImageClip(green, duration: 1.25)
                Transition.dissolve(duration: 0.5)
                ImageClip(green, duration: 1.25)
            }
            .placed(in: .rightHalf)
        }
        .preset(preset)
        .export(to: outputURL("region_group"))
        defer { try? FileManager.default.removeItem(at: url) }

        for time in [0.3, 1.0, 1.7] {
            let right = try await rgb(of: url, at: time, 0.75, 0.5)
            // Mid-dissolve the two greens mix a little darker.
            #expect(right.g > 150 && right.r < 60 && right.b < 60, "right half at \(time): \(right)")
            #expect(isRed(try await rgb(of: url, at: time, 0.25, 0.5)), "left half at \(time)")
        }
    }

    /// A shape mask fits the region the clip fills, not the whole frame.
    @Test func aShapeMaskFitsTheRegion() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).placed(in: .rightHalf).mask(.ellipse)
        }
        .preset(preset)
        .export(to: outputURL("region_mask"))
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.5)), "the ellipse's middle")
        // The ellipse touches the half's edges midway: its top middle is green, its
        // corners are not.
        #expect(isGreen(try await rgb(of: url, at: 0.5, 0.75, 0.04)), "top middle of the half")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.52, 0.05)), "the half's top-left corner")
        #expect(isRed(try await rgb(of: url, at: 0.5, 0.98, 0.95)), "the half's bottom-right corner")
    }
}
