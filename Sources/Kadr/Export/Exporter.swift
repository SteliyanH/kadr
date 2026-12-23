import Foundation
import AVFoundation

/// Cancelable, progress-reporting export of a ``Video``. Build with ``Video/exporter(to:)``.
///
/// ```swift
/// let exporter = video.exporter(to: outputURL)
/// for try await progress in exporter.run() {
///     print("\(Int(progress.fractionCompleted * 100))%")
/// }
/// ```
///
/// Call ``cancel()`` from any thread to abort the in-flight export. The stream will
/// then throw ``KadrError/cancelled``.
public final class Exporter: @unchecked Sendable {
    internal let clips: [any Clip]
    internal let audioTracks: [AudioTrack]
    internal let preset: Preset
    internal let overlays: [any Overlay]
    internal let crop: CropRegion?
    internal let multiInputCompositor: (any MultiInputCompositor)?
    internal let compositorWindow: CMTimeRange?
    internal let captions: [Caption]
    internal let quality: ExportQuality
    internal let outputURL: URL
    /// ``Video/imageFastPathClip`` of the video this exports.
    internal let imageFastPathClip: ImageClip?
    /// ``Video/effects`` of the video this exports.
    internal let effects: [any VideoEffect]
    /// ``Video/isTransparent`` of the video this exports.
    internal let transparent: Bool
    private let cancellationToken = CancellationToken()

    internal init(
        clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        overlays: [any Overlay] = [],
        crop: CropRegion? = nil,
        multiInputCompositor: (any MultiInputCompositor)? = nil,
        compositorWindow: CMTimeRange? = nil,
        captions: [Caption] = [],
        quality: ExportQuality = .automatic,
        imageFastPathClip: ImageClip? = nil,
        effects: [any VideoEffect] = [],
        transparent: Bool = false,
        outputURL: URL
    ) {
        self.clips = clips
        self.audioTracks = audioTracks
        self.preset = preset
        self.overlays = overlays
        self.crop = crop
        self.multiInputCompositor = multiInputCompositor
        self.compositorWindow = compositorWindow
        self.captions = captions
        self.quality = quality
        self.outputURL = outputURL
        self.imageFastPathClip = imageFastPathClip
        self.effects = effects
        self.transparent = transparent
    }

    /// Begin the export and yield ``ExportProgress`` updates. The final element is at
    /// `fractionCompleted == 1.0`. Throws ``KadrError`` on validation failure, the
    /// underlying export error, or ``KadrError/cancelled`` if ``cancel()`` was called.
    public func run() -> AsyncThrowingStream<ExportProgress, Error> {
        let token = cancellationToken

        return AsyncThrowingStream { continuation in
            Task { [clips, audioTracks, preset, overlays, crop, multiInputCompositor, compositorWindow, captions, quality, outputURL, imageFastPathClip, effects, transparent] in
                do {
                    guard !clips.isEmpty else {
                        throw KadrError.noClipsProvided
                    }

                    if token.isCancelled {
                        throw KadrError.cancelled
                    }

                    // Single ImageClip fast path, on the same terms as Video.export.
                    if let imageClip = imageFastPathClip {
                        continuation.yield(ExportProgress(fractionCompleted: 0))
                        _ = try await ImageEncoder.encode(
                            image: imageClip.image,
                            background: imageClip.backgroundColor,
                            duration: imageClip.duration,
                            preset: preset,
                            audioURL: imageClip.audioURL,
                            to: outputURL
                        )
                        continuation.yield(ExportProgress(fractionCompleted: 1.0, estimatedTimeRemaining: 0))
                        continuation.finish()
                        return
                    }

                    // Multi-clip path
                    let (builtInOverlays, renderableOverlays) = try Video.partition(overlays)
                    try Video.checkTransparent(outputURL, transparent: transparent, builtInOverlays: builtInOverlays)
                    let result = try await CompositionBuilder.build(
                        from: clips,
                        audioTracks: audioTracks,
                        preset: preset,
                        cropRect: crop?.resolved(in: preset.resolution),
                        multiInputCompositor: multiInputCompositor,
                        compositorWindow: compositorWindow,
                        videoEffects: effects,
                        renderableOverlays: renderableOverlays,
                        transparent: transparent
                    )

                    let stream = ExportEngine.export(
                        composition: result.composition,
                        audioMix: result.audioMix,
                        videoComposition: result.videoComposition,
                        overlays: builtInOverlays,
                        crop: crop,
                        preset: preset,
                        captions: captions,
                        quality: quality,
                        transparent: transparent,
                        to: outputURL,
                        cancellationToken: token
                    )

                    for try await progress in stream {
                        continuation.yield(progress)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Cancel the in-flight export. Safe to call from any thread. The ``run()`` stream
    /// will throw ``KadrError/cancelled``. No effect if the export already finished.
    public func cancel() {
        cancellationToken.cancel()
    }
}
