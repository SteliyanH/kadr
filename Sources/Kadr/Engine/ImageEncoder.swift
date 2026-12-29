import AVFoundation
import CoreMedia
import CoreVideo
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

internal enum ImageEncoder {

    /// Encodes `image` as a still video of the preset's size.
    ///
    /// The image keeps its shape. Without a `background` it fills the frame and its
    /// edges are cropped, as a `VideoClip` is. With one, the whole image is shown,
    /// centred on that colour. Before 1.3.2 the image was stretched to the frame's
    /// shape and `background` was ignored.
    static func encode(
        image: PlatformImage,
        background: PlatformColor? = nil,
        duration: CMTime,
        preset: Preset,
        size: CGSize? = nil,
        audioURL: URL?,
        to outputURL: URL
    ) async throws -> URL {
        // The preset's frame, unless the clip is laid out in a frame of its own.
        let resolution = size ?? preset.resolution
        let frameRate = preset.frameRate
        // Even, as H.264 wants.
        let width = max(Int((resolution.width / 2).rounded()) * 2, 2)
        let height = max(Int((resolution.height / 2).rounded()) * 2, 2)

        // If audio is needed, encode silent video to temp then merge
        let videoURL: URL
        if audioURL != nil {
            videoURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mp4")
        } else {
            videoURL = outputURL
        }

        // Remove existing file if present
        try? FileManager.default.removeItem(at: videoURL)

        try await encodeImageToVideo(
            image: image,
            background: background,
            duration: duration,
            width: width,
            height: height,
            frameRate: frameRate,
            codec: preset.codec,
            to: videoURL
        )

        guard let audioURL else {
            return videoURL
        }

        // Merge silent video with audio
        let mergedURL = outputURL
        try? FileManager.default.removeItem(at: mergedURL)
        try await mergeVideoWithAudio(videoURL: videoURL, audioURL: audioURL, duration: duration, to: mergedURL)

        // Clean up temp silent video
        try? FileManager.default.removeItem(at: videoURL)

        return mergedURL
    }

    /// How the encoded colours are to be read: as Rec. 709, whatever the frame's size.
    /// Without this a movie has no colour description, and AVFoundation takes a small
    /// one for Rec. 601 and a large one for Rec. 709, which shifts its colours.
    static let colorProperties: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    private static func encodeImageToVideo(
        image: PlatformImage,
        background: PlatformColor?,
        duration: CMTime,
        width: Int,
        height: Int,
        frameRate: Int,
        codec: Codec,
        to outputURL: URL
    ) async throws {
        // A transparent video keeps the image's alpha: HEVC with alpha, in a movie.
        let transparent = CompositionBuilder.transparent
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: transparent ? .mov : .mp4)

        let videoCodec: AVVideoCodecType = transparent ? .hevcWithAlpha : codec == .hevc ? .hevc : .h264
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: videoCodec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colorProperties
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        writer.add(videoInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = Int(CMTimeGetSeconds(duration) * Double(frameRate))
        guard totalFrames > 0 else {
            throw KadrError.noClipsProvided
        }

        let pixelBuffer = try createPixelBuffer(from: image, background: background, width: width, height: height)

        for frameIndex in 0..<totalFrames {
            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000) // 10ms
            }
            let presentationTime = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(frameRate))
            guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
            }
        }

        videoInput.markAsFinished()
        await writer.finishWriting()

        if writer.status == .failed {
            throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
        }
    }

    private static func createPixelBuffer(from image: PlatformImage, background: PlatformColor?, width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary,
            &pixelBuffer
        )

        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to create pixel buffer"]))
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to get pixel buffer base address"]))
        }

        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"]))
        }

        guard let cgImage = image.uprightCGImage else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to convert image to CGImage"]))
        }

        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        // A new pixel buffer holds whatever its memory last held, and filling with a
        // clear colour draws nothing over it, so it's cleared first.
        context.clear(frame)
        context.setFillColor(background?.cgColor ?? CGColor(gray: 0, alpha: CompositionBuilder.transparent ? 0 : 1))
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(cgImage, in: placement(of: CGSize(width: cgImage.width, height: cgImage.height), in: frame.size, fit: background != nil))

        return buffer
    }

    /// Where an image of `size` is drawn in a frame of `frame`, centred and keeping
    /// its shape: covering the frame (fill), or inside it (fit).
    static func placement(of size: CGSize, in frame: CGSize, fit: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: frame) }
        let scales = (frame.width / size.width, frame.height / size.height)
        let scale = fit ? min(scales.0, scales.1) : max(scales.0, scales.1)
        let drawn = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(
            x: (frame.width - drawn.width) / 2, y: (frame.height - drawn.height) / 2,
            width: drawn.width, height: drawn.height
        )
    }

    private static func mergeVideoWithAudio(
        videoURL: URL,
        audioURL: URL,
        duration: CMTime,
        to outputURL: URL
    ) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        // Add video track
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let sourceVideoTrack = videoTracks.first else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "No video track in encoded file"]))
        }
        let videoDuration = try await videoAsset.load(.duration)
        guard let compositionVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to add video track"]))
        }
        try compositionVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: sourceVideoTrack, at: .zero)

        // Add audio track
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        if let sourceAudioTrack = audioTracks.first {
            guard let compositionAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to add audio track"]))
            }
            let audioDuration = try await audioAsset.load(.duration)
            let insertDuration = CMTimeMinimum(audioDuration, videoDuration)
            try compositionAudioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: insertDuration), of: sourceAudioTrack, at: .zero)
        }

        // Export
        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create export session"]))
        }
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4

        await exportSession.export()

        if exportSession.status == .failed {
            throw KadrError.exportFailed(underlying: exportSession.error ?? NSError(domain: "Kadr", code: -1))
        }
    }
}
