import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// ``VideoEffect`` on clips (1.5): run per frame in the compositor, prepared once per
/// build and clip, after filters and compositors, with identity for crop and mask.
@Suite(.serialized)
struct EffectTests {

    private let preset: Preset = .custom(width: 128, height: 64, frameRate: 30, codec: .h264)

    // MARK: - Fixtures

    /// One second of 128×64 red.
    private func redClip() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("effect_\(UUID().uuidString).mov")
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

    private var redImage: PlatformImage {
        let context = CGContext(data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 64))
        #if canImport(AppKit)
        return NSImage(cgImage: context.makeImage()!, size: NSSize(width: 128, height: 64))
        #else
        return UIImage(cgImage: context.makeImage()!)
        #endif
    }

    /// Whether the frame at 0.5 s is white at its centre.
    private func isWhite(_ url: URL, at seconds: Double = 0.5) async throws -> Bool {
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
        let i = ((frame.height / 2) * frame.width + frame.width / 2) * 4
        return pixels[i] > 200 && pixels[i + 1] > 200 && pixels[i + 2] > 200
    }

    private func export(_ video: Video) async throws -> URL {
        try await video.preset(preset).export(to: FileManager.default.temporaryDirectory.appendingPathComponent("effect_out_\(UUID().uuidString).mp4"))
    }

    /// Paints the whole frame white.
    private struct Whiten: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            CIImage(color: .white).cropped(to: image.extent)
        }
    }

    /// Records what it's prepared for and every frame's context.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _prepared: [EffectClipInfo] = []
        private var _contexts: [EffectContext] = []
        private var _order: [String] = []
        func prepared(_ info: EffectClipInfo) { lock.withLock { _prepared.append(info) } }
        func rendered(_ context: EffectContext) { lock.withLock { _contexts.append(context) } }
        func ran(_ name: String) { lock.withLock { _order.append(name) } }
        var preparedFor: [EffectClipInfo] { lock.withLock { _prepared } }
        var contexts: [EffectContext] { lock.withLock { _contexts } }
        var order: [String] { lock.withLock { _order } }
    }

    private struct Recording: VideoEffect {
        let log: Log
        struct Renderer: VideoEffectRenderer {
            let log: Log
            func render(_ image: CIImage, context: EffectContext) -> CIImage {
                log.rendered(context)
                log.ran("effect")
                return image
            }
        }
        func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer {
            if case .clip(let info) = target { log.prepared(info) }
            #expect(setup.renderSize == CGSize(width: 128, height: 64))
            #expect(setup.frameRate == 30)
            return Renderer(log: log)
        }
    }

    private struct Failing: VideoEffect {
        struct Failure: Error {}
        func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer {
            throw Failure()
        }
    }

    // MARK: - Running

    @Test func anEffectRunsOnAVideoClip() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red).effect(Whiten()) })
        #expect(try await isWhite(url))
    }

    @Test func anEffectRunsOnAnImageClip() async throws {
        let url = try await export(Video { ImageClip(redImage, duration: 1).effect(Whiten()) })
        #expect(try await isWhite(url))
    }

    @Test func anEffectRunsOnATitle() async throws {
        let url = try await export(Video { TitleSequence("Hi", duration: 1).effect(Whiten()) })
        #expect(try await isWhite(url))
    }

    @Test func anEffectRunsNextToATransition() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: red).effect(Whiten())
        })
        #expect(try await isWhite(url, at: 1.5))
        #expect(try await !isWhite(url, at: 0.3))
    }

    @Test func aFailingPrepareFailsTheExport() async throws {
        let red = try await redClip()
        await #expect(throws: Failing.Failure.self) {
            _ = try await export(Video { VideoClip(url: red).effect(Failing()) })
        }
    }

    // MARK: - Preparation and context

    @Test func preparedOncePerClipWithWhatIsKnown() async throws {
        let red = try await redClip()
        let log = Log()
        let shared = Recording(log: log)
        _ = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...0.5).id("a").effect(shared)
            VideoClip(url: red).trimmed(to: 0.25...0.75).effect(shared)
        })
        let infos = log.preparedFor
        #expect(infos.count == 2)
        #expect(infos.map(\.id) == ["a", nil])
        #expect(infos.allSatisfy { $0.sourceURL == red })
        #expect(infos.map { $0.sourceTimeRange?.start.seconds } == [0, 0.25])
        #expect(infos.allSatisfy { abs($0.duration.seconds - 0.5) < 0.02 })
    }

    @Test func contextTimeIsClipRelative() async throws {
        let red = try await redClip()
        let log = Log()
        _ = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...0.5)
            VideoClip(url: red).trimmed(to: 0...0.5).effect(Recording(log: log))
        })
        let contexts = log.contexts
        #expect(!contexts.isEmpty)
        #expect(contexts.allSatisfy { $0.time.seconds >= -1e-6 && $0.time.seconds < 0.5 })
        #expect(contexts.allSatisfy { abs($0.compositionTime.seconds - $0.time.seconds - 0.5) < 0.02 })
        #expect(contexts.allSatisfy { $0.renderSize == CGSize(width: 128, height: 64) })
    }

    @Test func effectsRunAfterFiltersAndCompositors() async throws {
        let log = Log()
        let red = try await redClip()
        _ = try await export(Video {
            VideoClip(url: red)
                .effect(Recording(log: log))
                .compositor { image, _ in log.ran("compositor"); return image }
        })
        #expect(Array(log.order.prefix(2)) == ["compositor", "effect"])
    }

    // MARK: - Identity, crop and mask

    @Test func cropAndMaskAreEffects() {
        let clip = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
            .crop(at: .normalized(x: 0, y: 0), size: .normalized(width: 0.5, height: 0.5), anchor: .topLeft)
            .mask(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        #expect(clip.compositors.isEmpty)
        #expect(clip.effects.count == 2)
        let crop = try? #require(clip.effects.first as? CropEffect)
        #expect(crop == CropEffect(position: .normalized(x: 0, y: 0), size: .normalized(width: 0.5, height: 0.5), anchor: .topLeft))
        #expect(clip.effects.last is MaskEffect)
        #expect(CropEffect.typeID == "kadr.crop")
        #expect(MaskEffect.typeID == "kadr.mask")
    }

    @Test func cropEffectRoundTrips() throws {
        let crop = CropEffect(position: .pixels(x: 4, y: 8), size: .aspectFit(within: .normalized(width: 1, height: 1), sourceAspect: 1.5), anchor: .bottomRight)
        let data = try JSONEncoder().encode(crop)
        #expect(try JSONDecoder().decode(CropEffect.self, from: data) == crop)
    }

    // MARK: - Copies keep effects

    @Test func copiesKeepEffects() {
        let image = ImageClip(redImage, duration: 1).effect(Whiten())
            .id("x").at(time: 1).background(.red).withAudio(URL(fileURLWithPath: "/tmp/a.m4a"))
            .transform(Transform(scale: 0.5)).opacity(0.5).transformAnimation(nil).opacityAnimation(nil)
        #expect(image.effects.count == 1)
        let title = TitleSequence("Hi", duration: 1).effect(Whiten())
            .id("y").at(time: 1).transform(Transform(scale: 0.5)).opacity(0.5).transformAnimation(nil).opacityAnimation(nil)
        #expect(title.effects.count == 1)
        let video = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov")).effect(Whiten())
            .trimmed(to: 0...1).id("z").filter(.mono).muted()
        #expect(video.effects.count == 1)
    }

    // MARK: - Track and Video effects

    /// Whitens only where the frame is opaque, so a Track's effect shows where its clips are.
    private struct WhitenOpaque: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            CIImage(color: .white).cropped(to: image.extent).applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage.empty(),
                kCIInputMaskImageKey: image,
            ])
        }
    }

    private final class Targets: @unchecked Sendable {
        private let lock = NSLock()
        private var targets: [String] = []
        private var contexts: [EffectContext] = []
        func add(_ target: EffectTarget) {
            let name: String = switch target {
            case .clip: "clip"
            case .track: "track"
            case .video: "video"
            }
            lock.withLock { targets.append(name) }
        }
        func add(_ context: EffectContext) { lock.withLock { contexts.append(context) } }
        var all: [String] { lock.withLock { targets } }
        var allContexts: [EffectContext] { lock.withLock { contexts } }
    }

    private struct TargetRecording: VideoEffect {
        let log: Targets
        struct Renderer: VideoEffectRenderer {
            let log: Targets
            func render(_ image: CIImage, context: EffectContext) -> CIImage { log.add(context); return image }
        }
        func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer {
            log.add(target)
            return Renderer(log: log)
        }
    }

    /// Whether the frame at 0.5 s is white at (`x`, `y`) from the top-left.
    private func isWhite(_ url: URL, x: Int, y: Int) async throws -> Bool {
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
        return pixels[i] > 200 && pixels[i + 1] > 200 && pixels[i + 2] > 200
    }

    @Test func aVideoEffectDrawsOnTheWholeFrame() async throws {
        let red = try await redClip()
        let url = try await export(Video { VideoClip(url: red) }.effect(Whiten()))
        #expect(try await isWhite(url))
    }

    @Test func aVideoEffectDrawsAcrossATransition() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: red)
        }.effect(Whiten()))
        #expect(try await isWhite(url))
    }

    /// Inverts colour; reads colour and alpha apart, so a translucent frame comes out darker.
    private struct Invert: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            image.applyingFilter("CIColorInvert")
        }
    }

    /// The frame's colour at (`x`, `y`) from the top-left, at `seconds`.
    private func pixel(_ url: URL, at seconds: Double, x: Int = 64, y: Int = 32) async throws -> (r: Int, g: Int, b: Int) {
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
        let i = (y * frame.width + x) * 4
        return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
    }

    /// Mid-dissolve the composite is translucent; a video effect sees it opaque, as
    /// it's written. Inverting red, green and blue in the middle of the dissolve match
    /// a frame outside it; drawn translucent they came out about a quarter darker.
    /// (Red is the dissolve's own dip: two opacity ramps cover 75% at the middle.)
    /// Compared with each other rather than fixed numbers, because the encoders on
    /// hosted runners shift colours further than a Mac's does.
    @Test func aVideoEffectSeesAnOpaqueFrameMidDissolve() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Transition.dissolve(duration: 0.5)
            VideoClip(url: red)
        }.effect(Invert()))
        let solo = try await pixel(url, at: 0.3)
        let middle = try await pixel(url, at: 0.75)
        #expect(solo.g > 180)
        #expect(abs(middle.g - solo.g) < 20 && abs(middle.b - solo.b) < 20)
    }

    /// Where no clip is drawn, a video effect sees black: inverted, white.
    @Test func aVideoEffectSeesBlackAroundALaidOutClip() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red).transform(Transform(scale: 0.5))
        }.effect(Invert()))
        let corner = try await pixel(url, at: 0.5, x: 4, y: 4)
        #expect(corner.r > 200 && corner.g > 200 && corner.b > 200)
        let centre = try await pixel(url, at: 0.5)
        #expect(centre.r < corner.r - 100)
    }

    @Test func aVideoEffectIsPreparedForTheVideo() async throws {
        let red = try await redClip()
        let log = Targets()
        _ = try await export(Video {
            VideoClip(url: red).trimmed(to: 0...0.5)
            VideoClip(url: red).trimmed(to: 0...0.5)
        }.effect(TargetRecording(log: log)))
        #expect(log.all == ["video"])
        let contexts = log.allContexts
        #expect(!contexts.isEmpty)
        #expect(contexts.allSatisfy { abs($0.duration.seconds - 1) < 0.02 && $0.time == $0.compositionTime })
    }

    @Test func aTrackEffectDrawsOnlyOnItsClips() async throws {
        let red = try await redClip()
        let log = Targets()
        let url = try await export(Video {
            VideoClip(url: red)
            Track(at: 0) {
                VideoClip(url: red).transform(Transform(scale: 0.5))
            }
            .effect(WhitenOpaque())
            .effect(TargetRecording(log: log))
        })
        #expect(try await isWhite(url, x: 64, y: 32))       // the Track's clip, in the middle
        #expect(try await !isWhite(url, x: 4, y: 4))        // the main clip beneath, in a corner
        #expect(log.all == ["track"])
    }

    @Test func aTrackWithATransitionDrawsItsEffectInItsOwnBuild() async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Track(at: 0) {
                VideoClip(url: red).trimmed(to: 0...0.6)
                Transition.dissolve(duration: 0.1)
                VideoClip(url: red).trimmed(to: 0...0.6)
            }
            .effect(Whiten())
        })
        #expect(try await isWhite(url))
    }

    /// Counts a pixel as covered only where it's all there, so a faded clip isn't.
    private struct WhitenSolid: VideoEffect, VideoEffectRenderer {
        func render(_ image: CIImage, context: EffectContext) -> CIImage {
            let solid = image.applyingFilter("CIColorMatrix", parameters: [
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 10), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: -9),
            ])
            return CIImage(color: .white).cropped(to: image.extent).applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: image.extent), kCIInputMaskImageKey: solid,
            ])
        }
    }

    /// The Track is faded as a whole, after its effects, whether or not it has a transition.
    @Test(arguments: [false, true])
    func aTracksOpacityComesAfterItsEffects(hasTransition: Bool) async throws {
        let red = try await redClip()
        let url = try await export(Video {
            VideoClip(url: red)
            Track(at: 0) {
                VideoClip(url: red).trimmed(to: 0...0.6)
                if hasTransition { Transition.dissolve(duration: 0.1) }
                VideoClip(url: red).trimmed(to: 0...0.4)
            }
            .effect(WhitenSolid())
            .opacity(0.5)
        })
        let (_, g, b) = try await pixel(url, at: 0.3)
        #expect((100...190).contains(g) && (100...190).contains(b), "half white over red, not \(g), \(b)")
    }

    /// A Track's effect sees the frame as it's exported, without what the video's crop
    /// leaves out, whether or not it has a transition.
    @Test(arguments: [false, true])
    func aTracksEffectSeesTheCroppedFrame(hasTransition: Bool) async throws {
        let red = try await redClip()
        let log = Targets()
        _ = try await export(Video {
            VideoClip(url: red)
            Track(at: 0) {
                VideoClip(url: red).trimmed(to: 0...0.6)
                if hasTransition { Transition.dissolve(duration: 0.1) }
                VideoClip(url: red).trimmed(to: 0...0.4)
            }
            .effect(TargetRecording(log: log))
        }.crop(at: .topLeft, size: .normalized(width: 0.5, height: 0.5), anchor: .topLeft))
        #expect(!log.allContexts.isEmpty)
        #expect(log.allContexts.allSatisfy { $0.renderSize == CGSize(width: 64, height: 32) }, "\(log.allContexts.first?.renderSize ?? .zero)")
    }

    @Test func videoAndTrackEffectsRoute() {
        let a = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov"))
        #expect(CompositionBuilder.route(for: [a], multiInputCompositor: nil, videoEffects: [Whiten()]) == .multiTrack(inCompositor: true))
        #expect(CompositionBuilder.route(for: [a, Track(at: 0) { a }.effect(Whiten())], multiInputCompositor: nil) == .multiTrack(inCompositor: true))
        #expect(Video { ImageClip(redImage, duration: 1) }.effect(Whiten()).imageFastPathClip == nil)
        #expect(Track { a }.effect(Whiten()).opacity(0.5).effects.count == 1)
    }

    @Test func anImageWithAnEffectIsNotShortcut() {
        #expect(Video { ImageClip(redImage, duration: 1).effect(Whiten()) }.imageFastPathClip == nil)
    }
}
