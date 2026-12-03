import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage

/// Since 1.5 a clip's filters and ``Compositor``s run per frame in `KadrVideoCompositor`
/// instead of being pre-rendered to an intermediate file, and a ``MultiInputCompositor``
/// runs on a single track. The visual results are covered by the filter, crop, mask
/// and chroma-key suites, which now go through this path; this suite covers what is
/// new: that every route draws in the compositor, transitions included, orientation
/// and the context.
@Suite(.serialized)
struct CompositorPathTests {

    private let landscape: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)
    private let portrait: Preset = .custom(width: 64, height: 128, frameRate: 30, codec: .h264)

    // MARK: - Fixtures

    /// A one-second clip of 128×64 stored pixels: the left half red, the right half
    /// blue, tagged with `transform`.
    private func clip(transform: CGAffineTransform = .identity) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("compositor_path_\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 64,
        ])
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else {
            throw KadrError.unsupportedFormat("Could not start the fixture writer")
        }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            for y in 0..<64 {
                for x in 0..<128 {
                    let p = base + y * bytesPerRow + x * 4
                    if x < 64 { p[0] = 0; p[1] = 0; p[2] = 255 } else { p[0] = 255; p[1] = 0; p[2] = 0 }   // BGRA
                    p[3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private enum Colour { case red, blue, white, other }

    /// The colour at (`x`, `y`) from the top-left, half a second in.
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
        let i = (y * frame.width + x) * 4
        switch (pixels[i], pixels[i + 1], pixels[i + 2]) {
        case (200..., 200..., 200...): return .white
        case (150..., ..<90, ..<90): return .red
        case (..<90, ..<90, 150...): return .blue
        default: return .other
        }
    }

    private func export(_ video: Video) async throws -> URL {
        try await video.export(to: FileManager.default.temporaryDirectory.appendingPathComponent("compositor_path_out_\(UUID().uuidString).mp4"))
    }

    /// Paints the top-left quarter of the frame it's given white, in the frame's own
    /// (top-left origin) coordinates.
    private struct MarkTopLeft: Compositor {
        func process(image: CIImage, context: CompositorContext) -> CIImage {
            let e = image.extent
            let corner = CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.maxY - e.height / 2, width: e.width / 2, height: e.height / 2))
            return corner.composited(over: image)
        }
    }

    // MARK: - No pre-render

    /// Every route that inserts a clip with filters draws in the compositor, which runs
    /// them. (`FilterProcessor`, the pre-render, is gone.)
    @Test func everyRouteWithFiltersDrawsInTheCompositor() async throws {
        let source = try await clip()
        let filtered = VideoClip(url: source).filter(.mono)
        for clips: [any Clip] in [
            [filtered],
            [filtered, Transition.dissolve(duration: 0.25), VideoClip(url: source)],
            [VideoClip(url: source), filtered.at(time: 0.25)],
        ] {
            let result = try await CompositionBuilder.build(from: clips, audioTracks: [], preset: landscape)
            let composition = try #require(result.videoComposition)
            #expect(composition.customVideoCompositorClass == KadrVideoCompositor.self)
            let instructions = composition.instructions.compactMap { $0 as? KadrVideoCompositionInstruction }
            #expect(instructions.count == composition.instructions.count)
            #expect(instructions.contains { !$0.layerWork.isEmpty })
        }
    }

    @Test func aFilteredClipNextToATransitionIsDrawnWithItsWork() async throws {
        let source = try await clip()
        let url = try await export(Video {
            VideoClip(url: source).compositor(MarkTopLeft())
            Transition.dissolve(duration: 0.25)
            VideoClip(url: source)
        }.preset(landscape))
        #expect(try await colour(in: url, x: 8, y: 8) == .white)
        #expect(try await colour(in: url, x: 100, y: 32) == .blue)
    }

    /// A dissolve drawn by the compositor still dissolves: half way, both clips show.
    @Test func aDissolveIsDrawnByTheCompositor() async throws {
        let source = try await clip()
        let url = try await export(Video {
            VideoClip(url: source).filter(.saturation(1))       // engages the compositor, changes nothing
            Transition.dissolve(duration: 1)
            VideoClip(url: source).compositor(MarkTopLeft())
        }.preset(landscape))
        // The dissolve runs 0–1 s; at 0.5 s the incoming clip's white corner is half on.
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
        let green = Int(pixels[(8 * frame.width + 8) * 4 + 1])   // red under white: green comes only from white
        #expect((70...190).contains(green), "half-dissolved white corner, got green \(green)")
    }

    @Test func routes() {
        let a = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        let filtered = a.filter(.mono)
        func route(_ clips: [any Clip], compositor: Bool = false) -> CompositionBuilder.Route {
            CompositionBuilder.route(for: clips, multiInputCompositor: compositor ? AlphaCompositeBlender() : nil)
        }
        #expect(route([a]) == .simple)
        #expect(route([filtered]) == .multiTrack(inCompositor: true))
        #expect(route([a], compositor: true) == .multiTrack(inCompositor: true))
        #expect(route([filtered, Transition.dissolve(duration: 0.1), a]) == .transitions(inCompositor: true))
        #expect(route([a, Transition.dissolve(duration: 0.1), a]) == .transitions(inCompositor: false))
        #expect(route([a, Transition.dissolve(duration: 0.1), a], compositor: true) == .transitions(inCompositor: true))
        #expect(route([a, a.at(time: 1)]) == .multiTrack(inCompositor: false))
        #expect(route([a, filtered.at(time: 1)]) == .multiTrack(inCompositor: true))
    }

    // MARK: - Orientation

    /// A camera stores a portrait clip on its side. Its compositor must see it upright,
    /// as it did in the pre-render pass, and the result must be placed upright.
    @Test func aCompositorSeesARotatedClipUpright() async throws {
        // Rotated a quarter turn clockwise: the stored left half (red) is on top.
        let source = try await clip(transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 64, ty: 0))
        let url = try await export(Video { VideoClip(url: source).compositor(MarkTopLeft()) }.preset(portrait))
        #expect(try await colour(in: url, x: 8, y: 8) == .white)      // marked, upright top-left
        #expect(try await colour(in: url, x: 56, y: 8) == .red)       // top, unmarked
        #expect(try await colour(in: url, x: 32, y: 120) == .blue)    // bottom
    }

    // MARK: - Context and the multi-input compositor

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var contexts: [CompositorContext] = []
        func add(_ context: CompositorContext) { lock.withLock { contexts.append(context) } }
        var all: [CompositorContext] { lock.withLock { contexts } }
    }

    @Test func aCompositorGetsCompositionTimeAndTheCanvas() async throws {
        let source = try await clip()
        let seen = Seen()
        _ = try await export(Video {
            VideoClip(url: source).trimmed(to: 0...0.5)
            VideoClip(url: source).trimmed(to: 0...0.5).compositor { image, context in
                seen.add(context)
                return image
            }
        }.preset(landscape))
        let contexts = seen.all
        #expect(!contexts.isEmpty)
        #expect(contexts.allSatisfy { $0.renderSize == CGSize(width: 128, height: 64) })
        // The second clip shows source 0–0.5 s at composition 0.5–1 s; the pre-render
        // pass gave source time, which would be below 0.5.
        #expect(contexts.allSatisfy { $0.time.seconds >= 0.5 - 1e-6 && $0.time.seconds < 1 })
    }

    @Test func aVideoCompositorRunsOnAChainWithTransitions() async throws {
        let source = try await clip()
        let url = try await export(Video {
            VideoClip(url: source)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: source)
        }.preset(landscape).compositor { _, context in
            CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: context.renderSize))
        })
        #expect(try await colour(in: url, x: 100, y: 32) == .white)
    }

    @Test func aVideoCompositorRunsOnOneTrack() async throws {
        let source = try await clip()
        let url = try await export(Video { VideoClip(url: source) }.preset(landscape).compositor { _, context in
            CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: context.renderSize))
        })
        #expect(try await colour(in: url, x: 100, y: 32) == .white)
    }
}
