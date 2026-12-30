import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Runs of clips with transitions on the multi-track route (1.5): the chain, or a
/// ``Track``, drawn by `KadrVideoCompositor` as one layer instead of being exported to a
/// file of its own first.
///
/// Each test renders a composition both ways: the new one, and the pre-render by hand
/// (the run exported alone, then inserted as one clip), and compares the frames across
/// the transition. The reference has one more encode, so they're compared with a small
/// tolerance, and each test also checks a colour, so a blank pair can't pass.
@Suite(.serialized)
struct TransitionGroupTests {

    private let preset: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)

    // MARK: - Fixtures

    /// A 128×64 image: `left` on the left half, `right` on the right, in sRGB: a Mac's
    /// device RGB is its display's, where red isn't the red a video holds.
    private func image(_ left: CIColor, _ right: CIColor) -> PlatformImage {
        let context = CGContext(
            data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: left.red, green: left.green, blue: left.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        context.setFillColor(CGColor(srgbRed: right.red, green: right.green, blue: right.blue, alpha: 1))
        context.fill(CGRect(x: 64, y: 0, width: 64, height: 64))
        let cg = context.makeImage()!
        #if canImport(UIKit)
        return UIImage(cgImage: cg)
        #else
        return NSImage(cgImage: cg, size: NSSize(width: 128, height: 64))
        #endif
    }

    private var first: ImageClip { ImageClip(image(.red, .blue), duration: 1) }
    private var second: ImageClip { ImageClip(image(.yellow, .green), duration: 1) }
    /// A small white clip in the top-right corner, from 0.5 s: makes the composition
    /// multi-track, and must stay on top of the run.
    private var floater: ImageClip {
        ImageClip(image(.white, .white), duration: 1).at(time: 0.5)
            .transform(Transform(center: .topRight, scale: 0.25, anchor: .topRight))
    }

    private func export(_ video: Video) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transition_group_\(UUID().uuidString).mp4")
        return try await video.preset(preset).export(to: url)
    }

    /// RGBA pixels of the frame at `seconds`, top row first.
    private func frame(_ url: URL, at seconds: Double) async throws -> (pixels: [UInt8], width: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (pixels, image.width)
    }

    private func rgb(_ url: URL, at seconds: Double, x: Int, y: Int) async throws -> [Int] {
        let (pixels, width) = try await frame(url, at: seconds)
        let i = (y * width + x) * 4
        return [Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])]
    }

    /// Expects `url` and `reference` to show the same frames at `times`: on average
    /// within a few levels, as two encodes of one picture are.
    private func expectSameFrames(_ url: URL, _ reference: URL, at times: [Double], sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for time in times {
            let (a, _) = try await frame(url, at: time)
            let (b, _) = try await frame(reference, at: time)
            #expect(a.count == b.count, sourceLocation: sourceLocation)
            let difference = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            let mean = Double(difference) / Double(a.count)
            #expect(mean < 4, "\(mean) levels apart on average at \(time) s", sourceLocation: sourceLocation)
        }
    }

    /// The run exported on its own, as the multi-track route did before 1.5.
    private func preRendered(_ clips: [any Clip], effects: [any VideoEffect] = []) async throws -> VideoClip {
        let url = try await export(effects.reduce(Video { clips }) { $0.effect($1) })
        let duration = try await AVURLAsset(url: url).load(.duration)
        return VideoClip(url: url).trimmed(to: CMTimeRange(start: .zero, duration: duration))
    }

    /// Keeps the red channel. Linear in the colour, so it gives the same result before
    /// or after a frame is put over black.
    private struct RedOnly: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            ])
        }
    }

    private struct Invert: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage { image.applyingFilter("CIColorInvert") }
    }

    private struct Wipe: TransitionEffect {
        func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage {
            let edge = context.renderSize.width * progress
            return incoming.cropped(to: CGRect(x: 0, y: 0, width: edge, height: context.renderSize.height))
                .composited(over: outgoing)
        }
    }

    // MARK: - Structure

    @Test func aChainWithTransitionsIsOneLayerOnTwoTracks() async throws {
        let clips: [any Clip] = [first, Transition.dissolve(duration: 0.4), second, floater]
        #expect(CompositionBuilder.route(for: clips, multiInputCompositor: nil) == .multiTrack(inCompositor: true))
        let result = try await CompositionBuilder.build(from: clips, audioTracks: [], preset: preset)
        let instruction = try #require(result.videoComposition?.instructions.first as? KadrVideoCompositionInstruction)
        let group = try #require(instruction.transitionGroups.first)
        #expect(instruction.transitionGroups.count == 1)
        #expect(group.trackIDs.count == 2)
        #expect(group.pieces.count == 2)
        #expect(group.joins.count == 1)
        // The run's two tracks and the floater's, the run below.
        #expect(result.composition.tracks(withMediaType: .video).count == 3)
        #expect(instruction.requiredSourceTrackIDs.count == 3)
        #expect(Array(instruction.requiredSourceTrackIDs.prefix(2)) == group.trackIDs.map { NSNumber(value: $0) })
    }

    @Test func aTrackThatHoldsTracksIsStillBuiltSeparately() {
        let nested: [any Clip] = [first, Track(at: 0) { Track(at: 0) { second }; first }]
        #expect(!CompositionBuilder.hasTransitionGroups(nested))
        let withTransition: [any Clip] = [first, Track(at: 0) { first; Transition.fade(duration: 0.2); second }]
        #expect(CompositionBuilder.hasTransitionGroups(withTransition))
    }

    // MARK: - Same frames as the pre-render

    @Test func dissolve() async throws {
        let run: [any Clip] = [first, Transition.dissolve(duration: 0.4), second]
        let url = try await export(Video { run; floater })
        let piece = try await preRendered(run)
        let reference = try await export(Video { piece; floater })
        try await expectSameFrames(url, reference, at: [0.3, 0.65, 0.8, 0.95, 1.3])
        // Red into yellow, halfway: an even mix, about (255, 128, 0). Before 1.6 the
        // two opacity ramps stacked to red × ½ + yellow × ¼, about (191, 64, 0).
        let middle = try await rgb(url, at: 0.8, x: 32, y: 32)
        #expect(middle[0] > 235 && (100...155).contains(middle[1]) && middle[2] < 30, "\(middle)")
        let corner = try await rgb(url, at: 0.8, x: 124, y: 3)
        #expect(corner.allSatisfy { $0 > 220 }, "the floater stays on top, got \(corner)")
    }

    @Test func fade() async throws {
        let run: [any Clip] = [first, Transition.fade(duration: 0.4), second]
        let url = try await export(Video { run; floater })
        let piece = try await preRendered(run)
        let reference = try await export(Video { piece; floater })
        try await expectSameFrames(url, reference, at: [0.7, 0.9, 1.0, 1.1, 1.3])
        let black = try await rgb(url, at: 1.0, x: 32, y: 32)
        #expect(black.allSatisfy { $0 < 30 }, "the middle of a fade is black, got \(black)")
    }

    @Test func slideUnderACrop() async throws {
        // The crop keeps the right half: the slide moves the whole canvas, so what comes
        // into view is what the pre-render, made before the crop, showed.
        let crop = (position: Position.normalized(x: 0.5, y: 0), size: Size.normalized(width: 0.5, height: 1))
        let run: [any Clip] = [first, Transition.slide(direction: .fromLeft, duration: 0.4), second]
        let url = try await export(Video { run; floater }.crop(at: crop.position, size: crop.size, anchor: .topLeft))
        let piece = try await preRendered(run)
        let reference = try await export(
            Video { piece; floater }.crop(at: crop.position, size: crop.size, anchor: .topLeft)
        )
        try await expectSameFrames(url, reference, at: [0.3, 0.7, 0.8, 0.9, 1.3])
    }

    /// A clip wider than the frame is cut off at its edges as it slides away. The rest
    /// of it used to come into view over the next clip. A filter takes the other route,
    /// through kadr's own compositor.
    @Test(arguments: [false, true]) func aWideClipSlidesWithinTheFrame(filtered: Bool) async throws {
        let wide = FileManager.default.temporaryDirectory.appendingPathComponent("wide_\(UUID().uuidString).mp4")
        _ = try await Video { ImageClip(image(.white, .white), duration: 1) }
            .preset(.custom(width: 256, height: 64, frameRate: 30, codec: .h264)).export(to: wide)
        defer { try? FileManager.default.removeItem(at: wide) }
        let clip = filtered ? VideoClip(url: wide).filter(.brightness(0)) : VideoClip(url: wide)

        // A quarter of the way through, a quarter of the next clip is in view.
        let right = try await export(Video { clip; Transition.slide(direction: .fromRight, duration: 0.4); second })
        let yellow = try await rgb(right, at: 0.7, x: 112, y: 32)
        #expect(yellow[0] > 220 && yellow[1] > 220 && yellow[2] < 40, "the next clip's left edge, got \(yellow)")
        #expect(try await rgb(right, at: 0.7, x: 48, y: 32).allSatisfy { $0 > 220 })

        let left = try await export(Video { clip; Transition.slide(direction: .fromLeft, duration: 0.4); second })
        let green = try await rgb(left, at: 0.7, x: 16, y: 32)
        #expect(green[0] < 40 && green[1] > 100 && green[2] < 60, "the next clip's right edge, got \(green)")
        #expect(try await rgb(left, at: 0.7, x: 80, y: 32).allSatisfy { $0 > 220 })
    }

    @Test func effectTransition() async throws {
        let run: [any Clip] = [first, EffectTransition(Wipe(), duration: 0.4), second]
        let url = try await export(Video { run; floater })
        let piece = try await preRendered(run)
        let reference = try await export(Video { piece; floater })
        try await expectSameFrames(url, reference, at: [0.65, 0.8, 0.95])
    }

    @Test func aTrackWithEffectsAndOpacity() async throws {
        let run: [any Clip] = [first, Transition.dissolve(duration: 0.4), second]
        let background = ImageClip(image(.gray, .gray), duration: 2)
        let url = try await export(Video {
            background
            Track(at: 0.25) { run }.effect(RedOnly()).opacity(0.6)
        })
        let piece = try await preRendered(run, effects: [RedOnly()])
        let reference = try await export(Video {
            background
            Track(at: 0.25) { piece }.opacity(0.6)
        })
        try await expectSameFrames(url, reference, at: [0.1, 0.5, 1.05, 1.5, 1.9])
    }

    /// A Track's effects get an opaque frame during its transitions, as outside them.
    /// (The pre-render's mid-dissolve frame was translucent when its effects ran, so an
    /// effect like this one came out darker there.)
    @Test func trackEffectsSeeAnOpaqueFrameMidTransition() async throws {
        let url = try await export(Video {
            ImageClip(image(.black, .black), duration: 2)
            Track(at: 0) { first; Transition.dissolve(duration: 0.4); second }.effect(Invert())
        })
        // The inverse of about (255, 128, 0).
        let middle = try await rgb(url, at: 0.8, x: 32, y: 32)
        #expect(middle[2] > 225 && middle[0] < 30 && (100...155).contains(middle[1]), "\(middle)")
    }

    @Test func aLaidOutClipIsBlackAroundIt() async throws {
        // Before 1.5 a laid-out clip in a run was exported alone first, over black.
        let small = first.transform(Transform(scale: 0.5))
        let run: [any Clip] = [small, Transition.dissolve(duration: 0.4), second]
        let url = try await export(Video { run; floater })
        let baked = try await preRendered([small])
        let piece = try await preRendered([baked, Transition.dissolve(duration: 0.4), second])
        let reference = try await export(Video { piece; floater })
        try await expectSameFrames(url, reference, at: [0.3, 0.8, 1.3])
        #expect(try await rgb(url, at: 0.3, x: 4, y: 4).allSatisfy { $0 < 30 })
    }

    // MARK: - One input

    private final class Counts: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [Int] = []
        func record(_ count: Int) { lock.lock(); counts.append(count); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return counts }
    }

    private struct Counting: MultiInputCompositor {
        let counts: Counts
        func process(images: [CIImage], context: CompositorContext) -> CIImage {
            counts.record(images.count)
            return AlphaCompositeBlender().process(images: images, context: context)
        }
    }

    /// A ``MultiInputCompositor`` gets the run as one image, transitions included, as it
    /// got the pre-rendered file.
    @Test func aRunIsOneInputToAMultiInputCompositor() async throws {
        let counts = Counts()
        _ = try await export(Video {
            first
            Transition.dissolve(duration: 0.4)
            second
            ImageClip(image(.white, .white), duration: 1.6).at(time: 0)
                .transform(Transform(center: .topRight, scale: 0.25, anchor: .topRight))
        }.compositor(Counting(counts: counts)))
        #expect(!counts.all.isEmpty)
        #expect(Set(counts.all) == [2], "\(Set(counts.all))")
    }

    // MARK: - Audio

    @Test func clipAudioCrossfadesThroughTheRun() async throws {
        let wav = try #require(Bundle.module.url(forResource: "sample", withExtension: "wav"))
        let clips: [any Clip] = [
            first.withAudio(wav), Transition.dissolve(duration: 0.4), second.withAudio(wav), floater,
        ]
        let result = try await CompositionBuilder.build(from: clips, audioTracks: [], preset: preset)
        let ramps = result.audioMix?.inputParameters.filter { parameters in
            var start: Float = 0, end: Float = 0, range = CMTimeRange.invalid
            return parameters.getVolumeRamp(for: CMTime(seconds: 0.8, preferredTimescale: 600), startVolume: &start, endVolume: &end, timeRange: &range)
                && start != end
        } ?? []
        #expect(ramps.count == 2, "one ramp down, one up")
        let url = try await export(Video { clips })
        let audio = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first)
        #expect(abs(try await audio.load(.timeRange).duration.seconds - 1.6) < 0.1)
    }
}
