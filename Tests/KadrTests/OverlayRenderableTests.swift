import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// ``OverlayRenderable`` (1.5): overlays drawn per frame by code, in the compositor,
/// placed like any overlay. And an overlay kadr can't draw now throws.
@Suite(.serialized)
struct OverlayRenderableTests {

    private let preset: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)

    /// A white rectangle of `natural` size.
    private struct Box: OverlayRenderable, OverlayFrameSource {
        var position: Position = .center
        var size: Size?
        var anchor: Anchor = .center
        var opacity: Double = 1
        var layerID: LayerID?
        var visibilityRange: CMTimeRange?
        var natural = CGSize(width: 32, height: 16)
        func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource { self }
        func image(at time: CMTime, context: EffectContext) -> CIImage? {
            CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: natural))
        }
    }

    /// An overlay type kadr knows nothing about.
    private struct Mystery: Overlay {
        var position: Position = .center
        var size: Size?
        var anchor: Anchor = .center
        var opacity: Double = 1
        var layerID: LayerID?
    }

    private func redClip() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay_red_\(UUID().uuidString).mov")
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

    private enum Colour { case red, white, other }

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
        default: return .other
        }
    }

    private func colour(in url: URL, at seconds: Double = 0.5, x: Int, y: Int) async throws -> Colour {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try colour(try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image, x: x, y: y)
    }

    private func export(_ video: Video) async throws -> URL {
        try await video.preset(preset).export(to: FileManager.default.temporaryDirectory.appendingPathComponent("overlay_out_\(UUID().uuidString).mp4"))
    }

    // MARK: - Drawing and placement

    @Test func itIsDrawnWhereItIsPlaced() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }
            .overlay(Box(size: .normalized(width: 0.5, height: 0.5))))
        #expect(try await colour(in: url, x: 64, y: 32) == .white)
        #expect(try await colour(in: url, x: 4, y: 4) == .red)
    }

    @Test func withoutASizeItTakesItsImagesSize() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }
            .overlay(Box(position: .normalized(x: 0, y: 0), anchor: .topLeft)))
        #expect(try await colour(in: url, x: 4, y: 4) == .white)       // inside the 32×16 box
        #expect(try await colour(in: url, x: 40, y: 4) == .red)        // right of it
        #expect(try await colour(in: url, x: 4, y: 24) == .red)        // below it
    }

    @Test func itHonoursItsVisibilityRangeAndOpacity() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }
            .overlay(Box(size: .normalized(width: 1, height: 1), visibilityRange: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 4))))
            .overlay(Box(size: .normalized(width: 1, height: 1), opacity: 0)))
        #expect(try await colour(in: url, at: 0.1, x: 64, y: 32) == .white)
        #expect(try await colour(in: url, at: 0.6, x: 64, y: 32) == .red)
    }

    @Test func itShowsInThumbnails() async throws {
        let red = try await redClip()
        let thumbnail = try await Video { VideoClip(url: red) }
            .overlay(Box(size: .normalized(width: 1, height: 1)))
            .preset(preset).thumbnailGenerator().thumbnail(at: 0.5)
        #if canImport(UIKit)
        let image = try #require(thumbnail.cgImage)
        #else
        let image = try #require(thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #endif
        #expect(try colour(image, x: image.width / 2, y: image.height / 2) == .white)
    }

    @Test(.enabled(if: !ExportEngine.isOldIOSSimulator, "Core Animation overlays don't export on iOS Simulators before 27.0"))
    func itGoesAlongsideBuiltInOverlays() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }
            .overlay(Box(position: .normalized(x: 0, y: 0), anchor: .topLeft))
            .overlay(TextOverlay("Hi").position(.bottom)))
        #expect(try await colour(in: url, x: 4, y: 4) == .white)
    }

    @Test func itDoesNotBlockTheWriterPath() async throws {
        // Only Core Animation overlays need the export session; a bitrate request
        // with a renderable overlay takes the writer, with the overlay drawn.
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }
            .overlay(Box(size: .normalized(width: 0.5, height: 0.5)))
            .quality(.bitrate(1_000_000)))
        #expect(try await colour(in: url, x: 64, y: 32) == .white)
        #expect(ExportEngine.shouldUseWriter(bitrate: 1_000_000, overlays: try Video { VideoClip(url: red) }
            .overlay(Box()).partitionedOverlays().builtIn))
    }

    // MARK: - Unknown overlays and diagnose

    @Test func anUnknownOverlayThrows() async throws {
        let red = try await redClip()
        await #expect(throws: KadrError.self) {
            _ = try await export(Video { VideoClip(url: red) }.overlay(Mystery()))
        }
    }

    @Test func diagnose() async throws {
        let red = try await redClip()
        let unknown = await Video { VideoClip(url: red) }.overlay(Mystery()).preset(preset).diagnose(onOldIOSSimulator: false)
        #expect(unknown.map(\.kind) == [.unsupportedOverlay])
        // A renderable overlay doesn't crash the Simulator, so it isn't reported there.
        let simulator = await Video { VideoClip(url: red) }.overlay(Box()).preset(preset).diagnose(onOldIOSSimulator: true)
        #expect(simulator.isEmpty)
    }
}
