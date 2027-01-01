import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// ``EffectTransition`` (1.5): a transition drawn by a ``TransitionEffect``, placed and
/// timed like a dissolve.
@Suite(.serialized)
struct TransitionEffectTests {

    private let preset: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)

    /// One second of 128×64 in one colour, BGRA.
    private func clip(blue: UInt8, green: UInt8, red: UInt8) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transition_effect_\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else { throw KadrError.unsupportedFormat("writer") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            for i in 0..<(CVPixelBufferGetBytesPerRow(buffer) * 64 / 4) {
                base[i * 4] = blue; base[i * 4 + 1] = green; base[i * 4 + 2] = red; base[i * 4 + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private enum Colour { case red, blue, other }

    private func colour(in url: URL, at seconds: Double, x: Int) async throws -> Colour {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let context = try #require(CGContext(
            data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: frame.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let i = ((frame.height / 2) * frame.width + x) * 4
        switch (pixels[i], pixels[i + 1], pixels[i + 2]) {
        case (150..., ..<90, ..<90): return .red
        case (..<90, ..<90, 150...): return .blue
        default: return .other
        }
    }

    private func export(_ video: Video) async throws -> URL {
        try await video.preset(preset).export(to: FileManager.default.temporaryDirectory.appendingPathComponent("transition_effect_out_\(UUID().uuidString).mp4"))
    }

    /// The incoming clip from the left edge, `progress` of the way across.
    private struct Wipe: TransitionEffect {
        func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage {
            let edge = context.renderSize.width * progress
            return incoming.cropped(to: CGRect(x: 0, y: 0, width: edge, height: context.renderSize.height))
                .composited(over: outgoing)
        }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [(Double, EffectContext)] = []
        func add(_ progress: Double, _ context: EffectContext) { lock.withLock { values.append((progress, context)) } }
        var all: [(Double, EffectContext)] { lock.withLock { values } }
    }

    private struct Recording: TransitionEffect {
        let seen: Seen
        func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage {
            seen.add(progress, context)
            return incoming
        }
    }

    // MARK: - Drawing

    @Test func aWipeIsDrawnAcross() async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let blue = try await clip(blue: 255, green: 0, red: 0)
        let url = try await export(Video {
            VideoClip(url: red)
            EffectTransition(Wipe(), duration: 1)
            VideoClip(url: blue)
        })
        // Fully overlapping, the transition runs 0–1 s: half way, blue covers the left half.
        #expect(try await colour(in: url, at: 0.5, x: 16) == .blue)
        #expect(try await colour(in: url, at: 0.5, x: 112) == .red)
        // Near the end it covers nearly all of it. (The video is 1 s long; a frame
        // asked for past the end sometimes came back and sometimes failed.)
        #expect(try await colour(in: url, at: 0.95, x: 112) == .blue)
    }

    @Test func itOverlapsItsClipsLikeADissolve() async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let video = Video {
            VideoClip(url: red).trimmed(to: 0...1)
            EffectTransition(Wipe(), duration: 0.25)
            VideoClip(url: red).trimmed(to: 0...1)
        }
        #expect(abs(video.duration.seconds - 1.75) < 0.01)
        let url = try await export(video)
        #expect(abs(try await AVURLAsset(url: url).load(.duration).seconds - 1.75) < 0.05)
    }

    @Test func progressAndContext() async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let seen = Seen()
        _ = try await export(Video {
            VideoClip(url: red)
            EffectTransition(Recording(seen: seen), duration: 0.5)
            VideoClip(url: red)
        })
        let values = seen.all
        #expect(!values.isEmpty)
        #expect(values.allSatisfy { (0...1).contains($0.0) })
        #expect(values.allSatisfy { abs($0.1.duration.seconds - 0.5) < 0.01 })
        #expect(values.allSatisfy { abs($0.1.compositionTime.seconds - 0.5 - $0.1.time.seconds) < 0.02 })
        let progress = values.map(\.0).sorted()
        #expect(progress.first! < 0.1 && progress.last! > 0.9)
    }

    @Test func insideATrack() async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let blue = try await clip(blue: 255, green: 0, red: 0)
        let url = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...1)
            Track(at: 0) {
                VideoClip(url: red).trimmed(to: 0...0.5)
                EffectTransition(Wipe(), duration: 0.5)
                VideoClip(url: blue)
            }
        })
        #expect(try await colour(in: url, at: 0.25, x: 16) == .blue)
        #expect(try await colour(in: url, at: 0.25, x: 112) == .red)
    }

    /// In a region, the transition's frame is the region: a wipe goes across that, from
    /// its left edge.
    @Test func insideATrackInARegion() async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let blue = try await clip(blue: 255, green: 0, red: 0)
        let green = try await clip(blue: 0, green: 255, red: 0)
        let url = try await export(Video {
            VideoClip(url: green).trimmed(to: 0...1)
            Track(at: 0) {
                VideoClip(url: red).trimmed(to: 0...0.5)
                EffectTransition(Wipe(), duration: 0.5)
                VideoClip(url: blue)
            }
            .placed(in: .rightHalf)
        })
        #expect(try await colour(in: url, at: 0.25, x: 32) == .other)
        #expect(try await colour(in: url, at: 0.25, x: 74) == .blue)
        #expect(try await colour(in: url, at: 0.25, x: 118) == .red)
    }

    /// With the video cropped, the frame is what's left of it, next to other tracks or not.
    @Test(arguments: [false, true])
    func inACroppedVideo(nextToATrack: Bool) async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let blue = try await clip(blue: 255, green: 0, red: 0)
        let url = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...0.5)
            EffectTransition(Wipe(), duration: 0.5)
            VideoClip(url: blue)
            if nextToATrack { VideoClip(url: red).transform(Transform(center: .topLeft, scale: 0.1)).at(time: 0.0) }
        }.crop(at: .topLeft, size: .normalized(width: 0.5, height: 1), anchor: .topLeft))
        #expect(try await colour(in: url, at: 0.25, x: 20) == .blue)
        #expect(try await colour(in: url, at: 0.25, x: 44) == .red)
    }

    // MARK: - Placement and routing

    @Test(arguments: [
        "first", "last", "twoInARow",
    ])
    func placementRules(_ case: String) async throws {
        let red = try await clip(blue: 0, green: 0, red: 255)
        let a = VideoClip(url: red).trimmed(to: 0...1)
        let t = EffectTransition(Wipe(), duration: 0.25)
        let clips: [any Clip] = switch `case` {
        case "first": [t, a]
        case "last": [a, t]
        default: [a, t, Transition.dissolve(duration: 0.25), a]
        }
        await #expect(throws: KadrError.self) {
            _ = try await CompositionBuilder.build(from: clips, audioTracks: [], preset: preset)
        }
    }

    @Test func routesThroughTheCompositor() {
        let a = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        #expect(CompositionBuilder.route(for: [a, EffectTransition(Wipe(), duration: 0.1), a], multiInputCompositor: nil)
                == .transitions(inCompositor: true))
    }
}
