import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreMedia

/// Tests for 1.6 `VideoClip.freeze(at:for:)`.
///
/// The sample movie shows a different picture each second, so a held frame is
/// visible as the previous second's picture lasting into the next.
struct FreezeFrameTests {

    private let url = URL(fileURLWithPath: "/tmp/freeze.mov")

    // MARK: - Modifier

    @Test func freezeLengthensTheClip() {
        let clip = VideoClip(url: url).trimmed(to: 0...4).freeze(at: 1, for: 1.5)
        #expect(clip.freezeFrames.count == 1)
        #expect(clip.duration.seconds == 5.5)
    }

    @Test func freezesAddUp() {
        let clip = VideoClip(url: url).trimmed(to: 0...4)
            .freeze(at: 1, for: 1)
            .freeze(at: 3, for: 0.5)
        #expect(clip.duration.seconds == 5.5)
    }

    @Test func freezeCountsTheClipAsItPlays() {
        let clip = VideoClip(url: url).trimmed(to: 0...2).speed(0.5).freeze(at: 1, for: 1)
        #expect(clip.duration.seconds == 5)
    }

    @Test func emptyFreezeAddsNothing() {
        let clip = VideoClip(url: url).trimmed(to: 0...4)
        #expect(clip.freeze(at: 1, for: 0).freezeFrames.isEmpty)
        #expect(clip.freeze(at: 1, for: -1).freezeFrames.isEmpty)
    }

    @Test func negativeTimeHoldsTheFirstFrame() {
        let clip = VideoClip(url: url).freeze(at: -2, for: 1)
        #expect(clip.freezeFrames.first?.time == .zero)
    }

    @Test func freezeSurvivesLaterModifiers() {
        let clip = VideoClip(url: url)
            .freeze(at: 1, for: 1)
            .trimmed(to: 0...3)
            .muted()
            .opacity(0.5)
        #expect(clip.freezeFrames.count == 1)
    }

    @Test func freezeFramesSetterReplaces() {
        let clip = VideoClip(url: url)
            .freeze(at: 1, for: 1)
            .freezeFrames([
                FreezeFrame(time: CMTime(seconds: 2, preferredTimescale: 600), duration: CMTime(seconds: 0.5, preferredTimescale: 600)),
                FreezeFrame(time: .zero, duration: .zero),
            ])
        #expect(clip.freezeFrames == [
            FreezeFrame(time: CMTime(seconds: 2, preferredTimescale: 600), duration: CMTime(seconds: 0.5, preferredTimescale: 600)),
        ])
        #expect(clip.freezeFrames([]).freezeFrames.isEmpty)
    }

    // MARK: - Engine

    private func export(_ video: Video) async throws -> URL {
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("freeze_\(UUID().uuidString).mp4")
        return try await video.export(to: out)
    }

    /// An 8×8 thumbnail of the frame at `seconds`, for comparing pictures.
    private func signature(_ url: URL, at seconds: Double) async throws -> [UInt8] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let context = try #require(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .medium
        context.draw(frame, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: pixels, count: 8 * 8 * 4))
    }

    private func distance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
    }

    @Test func heldFrameShowsDuringTheFreeze() async throws {
        let movie = try await SampleMedia.movieFileURL(seconds: 4)
        let out = try await export(Video {
            VideoClip(url: movie).trimmed(to: 0...4).freeze(at: 0.9, for: 1)
        })
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(duration - 5) < 0.1)

        let before = try await signature(out, at: 0.8)
        let held = try await signature(out, at: 1.6)
        let after = try await signature(out, at: 2.4)    // 1.4 s into the source
        #expect(distance(before, held) < 6, "the held frame should match the one before the freeze")
        #expect(distance(before, after) > 15, "the clip should play on after the freeze")
    }

    @Test func freezeAtTheEndHoldsTheLastFrame() async throws {
        let movie = try await SampleMedia.movieFileURL(seconds: 2)
        let out = try await export(Video {
            VideoClip(url: movie).trimmed(to: 0...2).freeze(at: 10, for: 1)
        })
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(duration - 3) < 0.1)
        let last = try await signature(out, at: 1.9)
        let held = try await signature(out, at: 2.8)
        #expect(distance(last, held) < 6)
    }

    /// Placed after a transition, the clip's freeze is laid out with the rest of the
    /// chain and the video composition still covers the whole timeline.
    @Test(arguments: [
        Transition.fade(duration: 0.25),
        Transition.dissolve(duration: 0.25),
    ])
    func freezeAfterATransitionComposes(_ transition: Transition) async throws {
        let movie = try await SampleMedia.movieFileURL(seconds: 2)
        let clip = VideoClip(url: movie).trimmed(to: 0...2)
        let result = try await CompositionBuilder.build(
            from: [clip, transition, clip.speed(.hero(at: 1)).freeze(at: 0.5, for: 0.75)],
            audioTracks: [], preset: .auto
        )
        let videoComposition = try #require(result.videoComposition)
        #expect(try #require(videoComposition.instructions.last).timeRange.end == result.composition.duration)
        let valid = try await videoComposition.isValid(
            for: result.composition,
            timeRange: CMTimeRange(start: .zero, duration: result.composition.duration),
            validationDelegate: nil
        )
        #expect(valid)
    }

    /// A freeze on a clip with a start time goes through the multi-track route.
    @Test func freezeOnTheMultiTrackRouteExports() async throws {
        let movie = try await SampleMedia.movieFileURL(seconds: 2)
        let out = try await export(Video {
            VideoClip(url: movie).trimmed(to: 0...2)
            VideoClip(url: movie).trimmed(to: 0...1).freeze(at: 0.5, for: 1).at(time: 0.5).opacity(0.5)
        })
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        #expect(abs(duration - 2.5) < 0.1)
    }
}
