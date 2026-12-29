import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// ``RenderableClip`` (1.5): frames from code, placed like any clip. And a clip kadr
/// can't render now throws instead of being silently left out.
@Suite(.serialized)
struct RenderableClipTests {

    private let preset: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)

    /// A solid colour, at `size`, for `seconds`.
    private struct Solid: RenderableClip, ClipFrameSource {
        var seconds: Double = 1
        var color: CIColor = CIColor(red: 0, green: 0, blue: 1)
        var size = CGSize(width: 128, height: 64)
        var transform: Transform?
        var startTime: CMTime?
        var duration: CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: color).cropped(to: CGRect(origin: .zero, size: size))
        }
    }

    private final class Times: @unchecked Sendable {
        private let lock = NSLock()
        private var times: [Double] = []
        func add(_ t: Double) { lock.withLock { times.append(t) } }
        var all: [Double] { lock.withLock { times } }
    }

    private struct Clock: RenderableClip {
        let times: Times
        var duration: CMTime { CMTime(value: 1, timescale: 2) }
        struct Source: ClipFrameSource {
            let times: Times
            func frame(at time: CMTime, context: EffectContext) -> CIImage {
                times.add(time.seconds)
                return CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 128, height: 64))
            }
        }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { Source(times: times) }
    }

    /// A clip type kadr knows nothing about.
    private struct Mystery: Clip {
        var duration: CMTime { CMTime(value: 1, timescale: 1) }
    }

    private func redClip() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("renderable_red_\(UUID().uuidString).mov")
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
                base[i * 4] = 0; base[i * 4 + 1] = 0; base[i * 4 + 2] = 255; base[i * 4 + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private enum Colour { case red, blue, green, white, other }

    private func colour(_ frame: CGImage, x: Int, y: Int) throws -> Colour {
        let context = try #require(CGContext(
            data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: frame.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let i = (y * frame.width + x) * 4
        switch (pixels[i], pixels[i + 1], pixels[i + 2]) {
        case (200..., 200..., 200...): return .white
        case (150..., ..<90, ..<90): return .red
        case (..<90, ..<90, 150...): return .blue
        case (..<90, 150..., ..<90): return .green
        default: return .other
        }
    }

    private func colour(in url: URL, at seconds: Double, x: Int = 64, y: Int = 32) async throws -> Colour {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try colour(try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image, x: x, y: y)
    }

    private func export(_ video: Video) async throws -> URL {
        try await video.preset(preset).export(to: FileManager.default.temporaryDirectory.appendingPathComponent("renderable_out_\(UUID().uuidString).mp4"))
    }

    private struct Whiten: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            CIImage(color: .white).cropped(to: image.extent)
        }
    }

    // MARK: - Rendering

    /// A renderable clip with a layout of its own.
    private struct PlacedSolid: RenderableClip, ClipFrameSource {
        var duration: CMTime { CMTime(value: 1, timescale: 1) }
        var blendMode: BlendMode? { .screen }
        var region: Region? { .rightHalf }
        var fitBackground: FitBackground? { .clear }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        }
    }

    /// Preparing a renderable clip keeps how it's laid out and blended.
    @Test func preparingKeepsTheLayout() async throws {
        let setup = EffectSetup(renderSize: CGSize(width: 320, height: 180), frameRate: 30, ciContext: CIContext(), device: nil)
        let prepared = try await CompositionBuilder.preparingRenderables(in: [PlacedSolid()], setup: setup)
        let clip = try #require(prepared.first)
        #expect(clip.blendMode == .screen)
        #expect(clip.region == .rightHalf)
        #expect(clip.fitBackground == .clear)
    }

    /// Blue for its first half second, green after.
    private struct Changing: RenderableClip, ClipFrameSource {
        var duration: CMTime { CMTime(value: 1, timescale: 1) }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: time.seconds < 0.5 ? .blue : .green).cropped(to: CGRect(x: 0, y: 0, width: 128, height: 64))
        }
    }

    /// A clip whose frames change over its still placeholder is drawn every frame, not
    /// once: before 1.6 AVFoundation reused its first frame throughout.
    @Test func itsFramesChangeOverTime() async throws {
        let url = try await export(Video { Changing() })
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await colour(in: url, at: 0.2) == .blue)
        #expect(try await colour(in: url, at: 0.8) == .green)
    }

    @Test func itsFramesAreExported() async throws {
        let video = Video { Solid(seconds: 1.5) }
        #expect(abs(video.duration.seconds - 1.5) < 0.01)
        let url = try await export(video)
        #expect(try await colour(in: url, at: 0.5) == .blue)
        #expect(abs(try await AVURLAsset(url: url).load(.duration).seconds - 1.5) < 0.05)
    }

    @Test func itFillsTheFrameAtItsOwnSize() async throws {
        // Half the size, same shape: scaled up to fill, as a clip would be.
        let url = try await export(Video { Solid(size: CGSize(width: 64, height: 32)) })
        #expect(try await colour(in: url, at: 0.5, x: 4, y: 4) == .blue)
    }

    @Test func itTakesATransition() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Transition.dissolve(duration: 0.25)
            Solid()
        })
        #expect(try await colour(in: url, at: 0.3) == .red)
        #expect(try await colour(in: url, at: 1.5) == .blue)
    }

    @Test func itTakesATransformOverAnotherClip() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Solid(transform: Transform(scale: 0.5), startTime: .zero)
        })
        #expect(try await colour(in: url, at: 0.5) == .blue)
        #expect(try await colour(in: url, at: 0.5, x: 4, y: 4) == .red)
    }

    @Test func itTakesTrackEffects() async throws {
        let url = try await export(Video {
            Track { Solid() }.effect(Whiten())
        })
        #expect(try await colour(in: url, at: 0.5) == .white)
    }

    @Test func itsTimeIsClipRelative() async throws {
        let times = Times()
        let red = try await redClip()
        _ = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...0.5)
            Clock(times: times)
        })
        let seen = times.all.dropFirst()    // the first call measures the size
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { $0 >= -1e-6 && $0 < 0.5 })
    }

    @Test func itShowsInThumbnails() async throws {
        let thumbnail = try await Video { Solid() }.preset(preset).thumbnailGenerator().thumbnail(at: 0.5)
        #if canImport(UIKit)
        let image = try #require(thumbnail.cgImage)
        #else
        let image = try #require(thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #endif
        #expect(try colour(image, x: image.width / 2, y: image.height / 2) == .blue)
    }

    @Test func aZeroDurationIsRejected() async throws {
        await #expect(throws: KadrError.self) {
            _ = try await export(Video { Solid(seconds: 0) })
        }
    }

    // MARK: - Unknown clips

    @Test func anUnknownClipThrowsInsteadOfBeingDropped() async throws {
        let red = try await redClip()
        await #expect(throws: KadrError.self) {
            _ = try await export(Video { VideoClip(url: red); Mystery() })
        }
    }

    @Test func diagnoseReportsAnUnknownClip() async throws {
        let diagnostics = await Video { Mystery() }.preset(preset).diagnose(onOldIOSSimulator: false)
        #expect(diagnostics.map(\.kind) == [.unsupportedClip])
        #expect(diagnostics.first?.severity == .error)
        #expect(await Video { Solid() }.preset(preset).diagnose(onOldIOSSimulator: false).isEmpty)
    }
}
