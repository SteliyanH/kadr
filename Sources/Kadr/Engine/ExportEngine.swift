import AVFoundation
import CoreMedia

/// Wraps non-Sendable AVFoundation types for safe transfer across concurrency boundaries.
/// These are only accessed within a single Task body — no concurrent access occurs.
private struct ExportConfig: @unchecked Sendable {
    let composition: AVMutableComposition
    let audioMix: AVMutableAudioMix?
    let videoComposition: AVMutableVideoComposition?
    let overlays: [any Overlay]
    let crop: CropRegion?
    let preset: Preset
    let captions: [Caption]
    let outputURL: URL
    let cancellationToken: CancellationToken
    /// HEVC with alpha in a movie. Added in 1.6.
    let transparent: Bool

    var fileType: AVFileType { transparent ? .mov : .mp4 }
}

internal enum ExportEngine {

    /// Whether this is an iOS Simulator older than 27.0, the oldest that overlay exports
    /// have been checked on.
    static var isOldIOSSimulator: Bool {
        #if targetEnvironment(simulator) && os(iOS)
        if #available(iOS 27.0, *) { return false }
        return true
        #else
        return false
        #endif
    }

    /// The error thrown instead of an overlay export on an old iOS Simulator, or `nil`
    /// when the export can go ahead.
    ///
    /// Through 1.6.1 every overlay export was refused on the iOS Simulator: the video
    /// went through Core Animation, which tried to wrap AVFoundation's `malloc`-backed
    /// frames in an IOSurface, and libxpc kills the app for that. Only the overlays go
    /// through it now (see ``attachOverlays(_:to:of:renderSize:)``), and that works. The
    /// trap can't be caught, though, so Simulators it hasn't been checked on still get an
    /// error instead. Devices and macOS were never affected.
    static func simulatorOverlayError(hasOverlays: Bool, onOldIOSSimulator: Bool) -> KadrError? {
        guard hasOverlays, onOldIOSSimulator else { return nil }
        return KadrError.exportFailed(underlying: NSError(
            domain: "Kadr", code: -1,
            userInfo: [NSLocalizedDescriptionKey:
                "Exporting with overlays isn't supported on iOS Simulators before 27.0: an Apple "
                + "bug there can crash the app while Core Animation renders the overlays. Use a "
                + "newer Simulator, a device or macOS. See \"Known Platform Issues\" in the Kadr "
                + "documentation."]
        ))
    }

    /// Whether a composition can be encoded by the writer path.
    ///
    /// Two conditions, and the second is the interesting one.
    ///
    /// A bitrate must actually have been asked for — `.automatic` has nothing the
    /// session path cannot do, and routing it through a hand-written encoder would
    /// trade a well-tested code path for no gain.
    ///
    /// And there must be no overlays. Overlays are rendered by
    /// `AVVideoCompositionCoreAnimationTool`, which is an export-session facility —
    /// a reader/writer pipeline cannot use it. **An overlay-bearing composition sent
    /// down the writer path would export successfully with the overlays missing**,
    /// which is a far worse outcome than not honouring the bitrate. Until the writer
    /// path composites overlays itself, they pin the export to the session.
    static func shouldUseWriter(bitrate: Int?, overlays: [any Overlay]) -> Bool {
        bitrate != nil && overlays.isEmpty
    }

    /// What a passthrough export would drop, or `nil` when it would drop nothing the
    /// caller asked for.
    ///
    /// Passthrough copies source samples and cannot apply a video composition, so
    /// transitions, multi-track layout, clip transforms, crop and overlays all vanish
    /// while the export still reports success — the failure behind
    /// https://github.com/SteliyanH/kadr/issues/201. A composition with none of those
    /// still falls back: it loses the preset's resolution and codec, but its content
    /// is right.
    static func passthroughLoss(
        hasVideoComposition: Bool,
        hasOverlays: Bool = false,
        hasCrop: Bool = false
    ) -> String? {
        var lost: [String] = []
        if hasVideoComposition { lost.append("video composition (transitions, track layout, clip transforms)") }
        if hasOverlays { lost.append("overlays") }
        if hasCrop { lost.append("crop") }
        return lost.isEmpty ? nil : lost.joined(separator: ", ")
    }

    /// The error thrown instead of a passthrough export that would drop `lost`.
    static func incompatiblePresetError(presetName: String, lost: String) -> KadrError {
        KadrError.exportFailed(underlying: NSError(
            domain: "Kadr", code: -1,
            userInfo: [NSLocalizedDescriptionKey:
                "The \(presetName) export preset is not compatible with this composition, "
                + "and a passthrough copy would silently drop its \(lost)."]
        ))
    }

    static func export(
        composition: AVMutableComposition,
        audioMix: AVMutableAudioMix?,
        videoComposition: AVMutableVideoComposition? = nil,
        overlays: [any Overlay] = [],
        crop: CropRegion? = nil,
        preset: Preset,
        captions: [Caption] = [],
        quality: ExportQuality = .automatic,
        transparent: Bool = false,
        to outputURL: URL,
        cancellationToken: CancellationToken = CancellationToken()
    ) -> AsyncThrowingStream<ExportProgress, Error> {
        let requestedBitrate = quality.resolvedBitrate(forDuration: composition.duration)
        if shouldUseWriter(bitrate: requestedBitrate, overlays: overlays), let requestedBitrate {
            let cropRect = crop?.resolved(in: preset.resolution)
            return AssetWriterExporter.export(
                composition: composition,
                audioMix: audioMix,
                videoComposition: videoComposition
                    ?? PlaybackComposer.buildSimpleVideoComposition(for: composition, preset: preset, cropRect: cropRect),
                preset: preset,
                bitrate: requestedBitrate,
                captions: captions,
                transparent: transparent,
                to: outputURL,
                cancellationToken: cancellationToken
            )
        }

        let config = ExportConfig(
            composition: composition,
            audioMix: audioMix,
            videoComposition: videoComposition,
            overlays: overlays,
            crop: crop,
            preset: preset,
            captions: captions,
            outputURL: outputURL,
            cancellationToken: cancellationToken,
            transparent: transparent
        )

        return AsyncThrowingStream { continuation in
            Task {
                do {
                    if config.cancellationToken.isCancelled {
                        throw KadrError.cancelled
                    }
                    if let error = simulatorOverlayError(hasOverlays: !config.overlays.isEmpty, onOldIOSSimulator: isOldIOSSimulator) {
                        throw error
                    }

                    try? FileManager.default.removeItem(at: config.outputURL)

                    // Try the preferred preset first. Fall back to passthrough only when
                    // the copy would still be the movie that was asked for.
                    let preferredPreset = config.transparent
                        ? AVAssetExportPresetHEVCHighestQualityWithAlpha
                        : exportPresetName(for: config.preset)
                    // The alpha preset reports itself incompatible with a composition
                    // whose sources have no alpha, a renderable clip's placeholder
                    // for one, though kadr's compositor gives its frames alpha and the
                    // export works. A transparent export skips the check: there's no
                    // passthrough to fall back to, and the session reports a real
                    // failure itself.
                    let compatible = config.transparent ? true : await AVAssetExportSession.compatibility(
                        ofExportPreset: preferredPreset,
                        with: config.composition,
                        outputFileType: config.fileType
                    )
                    if !compatible, let lost = passthroughLoss(
                        hasVideoComposition: config.videoComposition != nil,
                        hasOverlays: !config.overlays.isEmpty,
                        hasCrop: config.crop != nil
                    ) {
                        throw incompatiblePresetError(presetName: preferredPreset, lost: lost)
                    }
                    let presetName = compatible ? preferredPreset : AVAssetExportPresetPassthrough

                    guard let exportSession = AVAssetExportSession(asset: config.composition, presetName: presetName) else {
                        throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create export session"]))
                    }

                    config.cancellationToken.register(exportSession)

                    exportSession.outputURL = config.outputURL
                    exportSession.outputFileType = config.fileType
                    exportSession.audioMix = config.audioMix
                    // The whole composition, edits included. Left to itself the session
                    // sometimes stopped at the last frame read from a file: under load, a
                    // freeze frame at the end of a video came out cut off or missing.
                    exportSession.timeRange = CMTimeRange(start: .zero, duration: config.composition.duration)
                    // Preserve audio pitch when clips are time-scaled by .speed(_:)
                    exportSession.audioTimePitchAlgorithm = .spectral

                    // v0.9.2 — bake captions as AVMetadataItem group.
                    if !config.captions.isEmpty {
                        exportSession.metadata = config.captions.map { $0.makeMetadataItem() }
                    }

                    // Apply video composition to enforce preset resolution/frame rate
                    // (only when using a non-passthrough preset that supports re-encoding)
                    if compatible, presetName != AVAssetExportPresetPassthrough {
                        let cropRect = config.crop?.resolved(in: config.preset.resolution)
                        let baseComposition: AVMutableVideoComposition?
                        if let provided = config.videoComposition {
                            // Already built by CompositionBuilder (transitions path) — that
                            // builder received cropRect and applied it to its instructions.
                            baseComposition = provided
                        } else {
                            // Simple path — build with crop applied here. Shared with the
                            // preview/thumbnail pipeline so both consumers use identical math.
                            baseComposition = PlaybackComposer.buildSimpleVideoComposition(
                                for: config.composition,
                                preset: config.preset,
                                cropRect: cropRect
                            )
                        }

                        if let videoComposition = baseComposition {
                            // When crop is set, overlays render in the cropped (post-crop)
                            // render space, so their layer matches the cropped renderSize.
                            if !config.overlays.isEmpty {
                                attachOverlays(
                                    config.overlays,
                                    to: videoComposition,
                                    of: config.composition,
                                    renderSize: cropRect?.size ?? config.preset.resolution
                                )
                            }
                            exportSession.videoComposition = videoComposition
                        }
                    }

                    let startTime = Date()
                    continuation.yield(ExportProgress(fractionCompleted: 0))

                    exportSession.exportAsynchronously { }

                    // Poll progress
                    while exportSession.status == .waiting || exportSession.status == .exporting {
                        try await Task.sleep(nanoseconds: 100_000_000) // 100ms
                        let progress = Double(exportSession.progress)
                        let estimated = estimateTimeRemaining(progress: progress, startTime: startTime)
                        continuation.yield(ExportProgress(fractionCompleted: progress, estimatedTimeRemaining: estimated))
                    }

                    switch exportSession.status {
                    case .completed:
                        continuation.yield(ExportProgress(fractionCompleted: 1.0, estimatedTimeRemaining: 0))
                        continuation.finish()
                    case .cancelled:
                        continuation.finish(throwing: KadrError.cancelled)
                    case .failed:
                        continuation.finish(throwing: KadrError.exportFailed(underlying: exportSession.error ?? NSError(domain: "Kadr", code: -1)))
                    default:
                        continuation.finish(throwing: KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unknown export status: \(exportSession.status.rawValue)"])))
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Draws `overlays` on top of `videoComposition`, as a track of their own.
    ///
    /// Core Animation renders only the overlays, into frames with alpha that AVFoundation
    /// hands over under an unused track ID, and the compositor draws that track last.
    /// The other way to use the animation tool, `postProcessingAsVideoLayer:in:`, puts the
    /// video itself through Core Animation, which changes it: every frame came out
    /// brighter (luma 126 became 141), and solid white when a custom compositor made the
    /// frames, or for some render sizes with an identity layer transform. It reproduces
    /// with plain AVFoundation, and setting the composition's colour properties doesn't
    /// help.
    ///
    /// The layer tree is built fresh per export: AVFoundation takes ownership of it.
    static func attachOverlays(
        _ overlays: [any Overlay],
        to videoComposition: AVMutableVideoComposition,
        of composition: AVComposition,
        renderSize: CGSize
    ) {
        let trackID = composition.unusedTrackID()
        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
            additionalLayer: OverlayRenderer.buildLayer(
                overlays: overlays,
                renderSize: renderSize,
                compositionDuration: composition.duration
            ),
            asTrackID: trackID
        )
        for case let instruction as AVMutableVideoCompositionInstruction in videoComposition.instructions {
            if let instruction = instruction as? KadrVideoCompositionInstruction {
                instruction.overlayTrackID = trackID
            } else {
                // Layer instructions list the top layer first.
                let layer = AVMutableVideoCompositionLayerInstruction()
                layer.trackID = trackID
                instruction.layerInstructions.insert(layer, at: 0)
            }
        }
        // Reassign in case the composition copied its instructions on set.
        videoComposition.instructions = videoComposition.instructions
    }

    private static func estimateTimeRemaining(progress: Double, startTime: Date) -> TimeInterval? {
        guard progress > 0.05 else { return nil }
        let elapsed = Date().timeIntervalSince(startTime)
        return elapsed / progress * (1.0 - progress)
    }

    private static func exportPresetName(for preset: Preset) -> String {
        switch preset.codec {
        case .hevc:
            return AVAssetExportPresetHEVCHighestQuality
        case .h264:
            return AVAssetExportPresetHighestQuality
        }
    }
}
