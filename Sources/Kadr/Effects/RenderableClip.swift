import AVFoundation
import CoreImage
import CoreMedia
import Foundation

/// A clip whose frames come from code rather than a file: a generated background, a
/// chart, a rendered scene.
///
/// ```swift
/// struct Gradient: RenderableClip, ClipFrameSource {
///     var duration: CMTime = CMTime(value: 3, timescale: 1)
///     func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
///     func frame(at time: CMTime, context: EffectContext) -> CIImage {
///         let shade = time.seconds / duration.seconds
///         return CIImage(color: CIColor(red: shade, green: 0.2, blue: 1 - shade))
///             .cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
///     }
/// }
/// ```
///
/// Its length is its `duration`, which must be more than zero. It's placed like any
/// clip, filling the video's frame, and takes `transform`, `opacity`, `startTime`,
/// Tracks and transitions like one. (To put effects on it, put it in a ``Track`` and
/// give the Track the effects.) Added in 1.5.
public protocol RenderableClip: Clip {
    /// Prepares the clip once per export, preview or thumbnail request. Slow work
    /// goes here.
    func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource
}

/// A prepared ``RenderableClip``: draws each frame, synchronously, on the render queue.
public protocol ClipFrameSource: Sendable {
    /// The frame at `time` since the clip's start. Its extent is the clip's size; the
    /// first frame's extent is used for every frame.
    func frame(at time: CMTime, context: EffectContext) -> CIImage
}

/// A ``RenderableClip`` prepared for one build, standing in for it in the clip tree.
/// The engine inserts a placeholder movie of the clip's size for its duration, and the
/// compositor draws ``source``'s frames in its place.
struct PreparedRenderable: Clip, Sendable {
    let source: any ClipFrameSource
    /// The size of the clip's frames, rounded up to even numbers for the encoder.
    let size: CGSize
    let duration: CMTime
    let clipID: ClipID?
    let startTime: CMTime?
    let transform: Transform?
    let transformAnimation: Animation<Transform>?
    let opacity: Double?
    let opacityAnimation: Animation<Double>?
    let blendMode: BlendMode?
    let region: Region?
    let fitBackground: FitBackground?

    init(_ clip: any RenderableClip, setup: EffectSetup) async throws {
        guard CMTimeCompare(clip.duration, .zero) > 0 else {
            throw KadrError.unsupportedFormat("A \(type(of: clip)) needs a duration of more than zero.")
        }
        let source = try await clip.prepare(in: setup)
        let first = source.frame(at: .zero, context: EffectContext(
            time: .zero, compositionTime: clip.startTime ?? .zero, duration: clip.duration, renderSize: setup.renderSize
        ))
        let extent = first.extent.isInfinite || first.extent.isEmpty
            ? CGRect(origin: .zero, size: setup.renderSize)
            : first.extent
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded(.up) * 2) }
        self.source = source
        self.size = CGSize(width: even(extent.width), height: even(extent.height))
        self.duration = clip.duration
        self.clipID = clip.clipID
        self.startTime = clip.startTime
        self.transform = clip.transform
        self.transformAnimation = clip.transformAnimation
        self.opacity = clip.opacity
        self.opacityAnimation = clip.opacityAnimation
        self.blendMode = clip.blendMode
        self.region = clip.region
        self.fitBackground = clip.fitBackground
    }
}

/// One-frame black movies, one per size, that ``PreparedRenderable``s are inserted as.
enum RenderablePlaceholder {
    /// How long a placeholder file is. Inserted, it's scaled to the clip's duration.
    static let length = CMTime(value: 1, timescale: 1)

    private actor Cache {
        var urls: [String: URL] = [:]
        func url(for size: CGSize) async throws -> URL {
            let key = "\(Int(size.width))x\(Int(size.height))"
            if let url = urls[key], FileManager.default.fileExists(atPath: url.path) { return url }
            let url = try await RenderablePlaceholder.write(size: size)
            urls[key] = url
            return url
        }
    }
    private static let cache = Cache()

    static func url(for size: CGSize) async throws -> URL {
        try await cache.url(for: size)
    }

    private static func write(size: CGSize) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kadr-renderable-\(Int(size.width))x\(Int(size.height))-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: ImageEncoder.colorProperties,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else {
            throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
        }
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1)) }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        adaptor.append(buffer, withPresentationTime: .zero)
        input.markAsFinished()
        writer.endSession(atSourceTime: length)
        await writer.finishWriting()
        if let error = writer.error { throw KadrError.exportFailed(underlying: error) }
        return url
    }
}
