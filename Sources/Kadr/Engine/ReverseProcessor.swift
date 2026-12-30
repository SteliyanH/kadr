import AVFoundation
import CoreMedia

internal enum ReverseProcessor {

    /// How much of the video is decoded at a time. Frames are read a segment at a
    /// time from the end, so only this much is ever held in memory: before 1.6 the
    /// whole clip was, about 2.4 GB for ten seconds of 1080p.
    static let segmentSeconds = 1.0

    /// Writes the part of the video in `trim`, or all of it, backwards to a file that
    /// starts at zero and lasts as long as that part.
    static func reverse(videoAt url: URL, trim: CMTimeRange? = nil) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)

        guard let videoTrack = videoTracks.first else {
            throw KadrError.invalidURL(url)
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let timescale = try await videoTrack.load(.naturalTimeScale)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let whole = try await videoTrack.load(.timeRange)
        let timeRange = trim.map { $0.intersection(whole) } ?? whole
        guard timeRange.duration > .zero else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "The clip's trim is past the end of \(url.lastPathComponent)",
            ]))
        }

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        try? FileManager.default.removeItem(at: outputURL)

        // Reading and writing block, so they run on a thread of their own, not on
        // the cooperative pool. See `BlockingWork`.
        nonisolated(unsafe) let track = videoTrack
        try await BlockingWork.run("reverse") { cancellation in
            try writeReversed(
                asset: asset, track: track, range: timeRange,
                size: naturalSize, timescale: timescale, transform: preferredTransform,
                to: outputURL, cancellation: cancellation
            )
        }
        return outputURL
    }

    private static func writeReversed(
        asset: AVAsset, track: AVAssetTrack, range: CMTimeRange,
        size: CGSize, timescale: CMTimeScale, transform: CGAffineTransform,
        to outputURL: URL, cancellation: BlockingWork.Cancellation
    ) throws {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        writerInput.expectsMediaDataInRealTime = false
        // The frames are copied as stored, so the copy has to keep the source's
        // orientation tag too, or a portrait clip comes back sideways.
        writerInput.transform = transform
        // A trim can fall between the source's own ticks, so a coarse scale is made finer.
        var ticks = max(timescale, 1)
        while ticks < 10_000 { ticks *= 10 }
        writerInput.mediaTimeScale = ticks
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ]
        )
        writer.add(writerInput)
        guard writer.startWriting() else {
            throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
        }
        writer.startSession(atSourceTime: .zero)

        let segment = CMTime(seconds: segmentSeconds, preferredTimescale: 600)
        // A frame shows until the next one starts, so backwards it comes in at that time.
        // That keeps every frame's own length, whatever the source's frame rate does.
        var nextStart = range.end
        var end = range.end
        while end > range.start {
            try cancellation.check()
            let start = max(range.start, end - segment)
            for frame in try frames(of: asset, track: track, from: start, to: end, isFirst: start == range.start).reversed() {
                // Shown for less than a tick: it would land on the next frame's time.
                if nextStart - frame.time < CMTime(value: 1, timescale: ticks) { continue }
                while !writerInput.isReadyForMoreMediaData {
                    try cancellation.check()
                    Thread.sleep(forTimeInterval: 0.005)
                }
                guard adaptor.append(frame.pixels, withPresentationTime: range.end - nextStart) else {
                    throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
                }
                nextStart = frame.time
            }
            end = start
        }

        writerInput.markAsFinished()
        writer.endSession(atSourceTime: range.duration)
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        if writer.status != .completed {
            throw KadrError.exportFailed(underlying: writer.error ?? NSError(domain: "Kadr", code: -1))
        }
    }

    /// The decoded frames that start in `start..<end`, in order. A reader asked for a
    /// range can also return the frame showing at its start, which belongs to the
    /// segment before; filtering by start time gives each frame to one segment. The first
    /// segment has none before it, so there that frame is kept, from `start` on.
    private static func frames(
        of asset: AVAsset, track: AVAssetTrack, from start: CMTime, to end: CMTime, isFirst: Bool
    ) throws -> [(time: CMTime, pixels: CVPixelBuffer)] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: start, end: end)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        ])
        reader.add(output)
        guard reader.startReading() else {
            throw KadrError.exportFailed(underlying: reader.error ?? NSError(domain: "Kadr", code: -1))
        }
        var frames: [(time: CMTime, pixels: CVPixelBuffer)] = []
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            guard time >= start || isFirst, time < end, let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            // Another that starts by then is the one showing.
            if time <= start { frames.removeAll() }
            frames.append((max(time, start), pixels))
        }
        guard reader.status == .completed else {
            throw KadrError.exportFailed(underlying: reader.error ?? NSError(domain: "Kadr", code: -1))
        }
        return frames
    }
}
