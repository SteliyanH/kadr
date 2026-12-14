import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The file format of ``Video/exportAnimatedImage(to:format:frameRate:loopCount:)``.
/// Added in 1.6.
public enum AnimatedImageFormat: Sendable, Equatable {
    /// A GIF: plays everywhere, in 256 colours a frame.
    case gif
    /// An animated PNG: full colour, larger files. Browsers and Apple platforms play it.
    case png

    var typeIdentifier: String {
        switch self {
        case .gif: return UTType.gif.identifier
        case .png: return UTType.png.identifier
        }
    }
}

/// The file format of each frame from ``Video/exportFrames(to:format:frameRate:)``.
/// Added in 1.6.
public enum ImageFormat: Sendable, Equatable {
    /// Lossless.
    case png
    /// Lossy, at a `quality` from `0` (smallest) to `1` (best).
    case jpeg(quality: Double = 0.9)
    /// Lossy and smaller than JPEG, at a `quality` from `0` to `1`. Not every device can
    /// write HEIC: where it can't, the export throws ``KadrError/unsupportedFormat(_:)``.
    case heic(quality: Double = 0.9)

    var typeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .heic: return UTType.heic.identifier
        }
    }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }

    var properties: [CFString: Any] {
        switch self {
        case .png: return [:]
        case .jpeg(let quality), .heic(let quality):
            return [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0), 1)]
        }
    }
}

extension Video {

    // MARK: - Audio

    /// Exports only the sound, as an AAC `.m4a` file: the clips' audio, the music, the
    /// voice-over, with their fades, ducking and volumes, as long as the video.
    ///
    /// ```swift
    /// let podcast = try await video.exportAudio(to: audioURL)
    /// ```
    ///
    /// Throws ``KadrError/exportFailed(underlying:)`` if the video has no sound. Added
    /// in 1.6.
    public func exportAudio(to url: URL) async throws -> URL {
        guard !clips.isEmpty else { throw KadrError.noClipsProvided }
        let result = try await CompositionBuilder.build(from: clips, audioTracks: audioTracks, preset: preset)
        let composition = result.composition
        guard !(try await composition.loadTracks(withMediaType: .audio)).isEmpty else {
            throw KadrError.exportFailed(underlying: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "The video has no sound to export."]
            ))
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw KadrError.exportFailed(underlying: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Couldn't create an audio export session."]
            ))
        }
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        session.outputFileType = .m4a
        session.audioMix = result.audioMix
        session.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        session.audioTimePitchAlgorithm = .spectral
        try await FormatExport.run(session)
        return url
    }

    // MARK: - Animated images

    /// Exports the video as an animated GIF or PNG, `frameRate` frames a second, with no
    /// sound. Everything the video shows is in it: effects, overlays, captions.
    ///
    /// The image is the size of the video's ``Preset``, so pick a small one: a GIF the
    /// size of a 1080p video is tens of megabytes.
    ///
    /// ```swift
    /// let gif = try await video
    ///     .preset(.custom(width: 480, height: 270, frameRate: 30, codec: .h264))
    ///     .exportAnimatedImage(to: gifURL)
    /// ```
    ///
    /// `loopCount` is how many times it plays: `0`, the default, loops for ever. Frame
    /// rates above 50 play slower in most browsers, which time GIF frames in hundredths
    /// of a second. Added in 1.6.
    public func exportAnimatedImage(
        to url: URL,
        format: AnimatedImageFormat = .gif,
        frameRate: Int = 15,
        loopCount: Int = 0
    ) async throws -> URL {
        let frameRate = max(frameRate, 1)
        let times = FormatExport.frameTimes(duration: duration, frameRate: frameRate)
        try? FileManager.default.removeItem(at: url)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, format.typeIdentifier as CFString, times.count, nil
        ) else { throw KadrError.unsupportedFormat(format.typeIdentifier) }

        let delay = 1.0 / Double(frameRate)
        let fileProperties: [CFString: Any]
        let frameProperties: [CFString: Any]
        switch format {
        case .gif:
            fileProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]]
            frameProperties = [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
            ]]
        case .png:
            fileProperties = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: loopCount]]
            frameProperties = [kCGImagePropertyPNGDictionary: [
                kCGImagePropertyAPNGDelayTime: delay, kCGImagePropertyAPNGUnclampedDelayTime: delay,
            ]]
        }
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        try await FormatExport.forEachFrame(of: self, at: times) { _, image in
            CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw KadrError.exportFailed(underlying: NSError(
                domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Couldn't write \(url.lastPathComponent)."]
            ))
        }
        return url
    }

    // MARK: - Image sequences

    /// Exports the video as one image per frame into `directory`, named `frame_00000`,
    /// `frame_00001` and so on, and returns their URLs in order. Everything the video
    /// shows is in them: effects, overlays, captions.
    ///
    /// ```swift
    /// let stills = try await video.exportFrames(to: folderURL, format: .jpeg(quality: 0.8), frameRate: 1)
    /// ```
    ///
    /// `frameRate` defaults to the preset's, so every frame of the video is written;
    /// pass a lower one for one image every so often. The directory is created if it
    /// doesn't exist, and files of the same name in it are replaced. Added in 1.6.
    public func exportFrames(
        to directory: URL,
        format: ImageFormat = .png,
        frameRate: Int? = nil
    ) async throws -> [URL] {
        let frameRate = max(frameRate ?? preset.frameRate, 1)
        let times = FormatExport.frameTimes(duration: duration, frameRate: frameRate)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(format.typeIdentifier) else {
            throw KadrError.unsupportedFormat(format.typeIdentifier)
        }
        let digits = max(5, String(times.count).count)
        var urls: [URL] = []
        try await FormatExport.forEachFrame(of: self, at: times) { index, image in
            let name = "frame_" + String(repeating: "0", count: max(digits - String(index).count, 0)) + String(index)
            let url = directory.appendingPathComponent(name).appendingPathExtension(format.fileExtension)
            try? FileManager.default.removeItem(at: url)
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.typeIdentifier as CFString, 1, nil) else {
                throw KadrError.unsupportedFormat(format.typeIdentifier)
            }
            CGImageDestinationAddImage(destination, image, format.properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw KadrError.exportFailed(underlying: NSError(
                    domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Couldn't write \(url.lastPathComponent)."]
                ))
            }
            urls.append(url)
        }
        return urls
    }
}

/// Shared work of the format exports.
enum FormatExport {

    /// `frameRate` times a second through `duration`, from `0`, one for each frame that
    /// starts before the end.
    static func frameTimes(duration: CMTime, frameRate: Int) -> [CMTime] {
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { return [] }
        let count = max(Int((seconds * Double(frameRate) - 1e-6).rounded(.up)), 1)
        return (0..<count).map { CMTime(value: CMTimeValue($0), timescale: CMTimeScale(frameRate)) }
    }

    /// Exports `video` to a temporary movie, at a bitrate high enough not to show, and
    /// calls `body` with each of its frames at `times`, in order. Going through a real
    /// export keeps everything the export draws: overlays, captions, effects.
    static func forEachFrame(
        of video: Video,
        at times: [CMTime],
        _ body: (Int, CGImage) throws -> Void
    ) async throws {
        guard !times.isEmpty else { return }
        let movie = FileManager.default.temporaryDirectory
            .appendingPathComponent("kadr-frames-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: movie) }
        let size = video.preset.resolution
        let pixels = Double(size.width * size.height)
        let bitrate = Int(pixels * Double(video.preset.frameRate) * 0.5)
        _ = try await video.quality(.bitrate(max(bitrate, 2_000_000))).export(to: movie)

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = true
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            try body(index, try await generator.image(at: time).image)
        }
    }

    /// Runs `session` to the end, throwing if it doesn't complete.
    static func run(_ session: AVAssetExportSession) async throws {
        nonisolated(unsafe) let session = session
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        switch session.status {
        case .completed: return
        case .cancelled: throw KadrError.cancelled
        default:
            throw KadrError.exportFailed(underlying: session.error ?? NSError(domain: "Kadr", code: -1))
        }
    }
}
