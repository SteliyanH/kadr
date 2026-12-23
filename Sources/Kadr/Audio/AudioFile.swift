import AVFoundation
import CoreMedia
import Foundation

/// What is in an audio file. Added to kadr in 1.5, from kadr-audio.
public struct AudioFileInfo: Sendable, Equatable {
    /// How long the audio runs.
    public let duration: CMTime
    /// Sample rate in hertz, or `nil` when the file doesn't report one.
    public let sampleRate: Double?
    /// Channel count, or `nil` when unreported.
    public let channelCount: Int?

    public init(duration: CMTime, sampleRate: Double?, channelCount: Int?) {
        self.duration = duration
        self.sampleRate = sampleRate
        self.channelCount = channelCount
    }
}

/// Why an audio file can't be used. Added to kadr in 1.5, from kadr-audio.
public enum AudioFileError: Error, Sendable, Equatable {
    /// Nothing in the file is an audio track: a renamed video, or a `.m4a` that
    /// turns out to be video only.
    case noAudioTrack(fileName: String)
    /// The file exists but can't be read as media at all.
    case unreadable(fileName: String)
    /// The audio has no duration to speak of.
    case empty(fileName: String)
}

extension AudioFileError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .noAudioTrack(name): return "“\(name)” doesn't contain any audio."
        case let .unreadable(name): return "“\(name)” couldn't be opened."
        case let .empty(name): return "“\(name)” is empty."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .noAudioTrack: return "Pick a music or voice file — a video file won't work here."
        case .unreadable: return "The file may be damaged, or in a format this device can't read."
        case .empty: return nil
        }
    }
}

/// Checking an audio file before it reaches a composition.
///
/// A file picker returns a URL, and a content-type filter is a guess: `.audio`
/// admits files with no decodable audio track, and a user can rename anything.
/// Handing such a URL to ``AudioTrack`` builds a composition that exports silently
/// wrong. Added to kadr in 1.5, from kadr-audio.
public enum AudioFile {
    /// Reads what is in the file, or throws explaining why it can't be used.
    ///
    /// ```swift
    /// let info = try await AudioFile.inspect(url)
    /// ```
    public static func inspect(_ url: URL) async throws -> AudioFileInfo {
        let name = url.lastPathComponent
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw AudioFileError.unreadable(fileName: name)
        }
        guard let track = tracks.first else { throw AudioFileError.noAudioTrack(fileName: name) }
        let duration = (try? await asset.load(.duration)) ?? .zero
        guard duration.seconds.isFinite, duration.seconds > 0 else { throw AudioFileError.empty(fileName: name) }
        let basic = try? await streamDescription(of: track)
        return AudioFileInfo(
            duration: duration,
            sampleRate: basic.map(\.mSampleRate),
            channelCount: basic.map { Int($0.mChannelsPerFrame) }
        )
    }

    /// An ``AudioTrack`` for `url`, after checking it's usable: one asset load that
    /// turns a silent failure at export into a sentence at import.
    public static func audioTrack(for url: URL) async throws -> AudioTrack {
        _ = try await inspect(url)
        return AudioTrack(url: url)
    }

    static func streamDescription(of track: AVAssetTrack) async throws -> AudioStreamBasicDescription? {
        let descriptions = try await track.load(.formatDescriptions)
        return descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
    }
}

extension Loudness {
    /// Integrated loudness of an audio or video file's first audio track.
    ///
    /// Reads every sample, in chunks, at the file's own sample rate; memory stays at
    /// a few kilobytes a minute however long the file is. More than two channels are
    /// mixed down to stereo by the decoder.
    public static func measure(url: URL) async throws -> LoudnessMeasurement {
        let name = url.lastPathComponent
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        do { tracks = try await asset.loadTracks(withMediaType: .audio) }
        catch { throw AudioFileError.unreadable(fileName: name) }
        guard let track = tracks.first else { throw AudioFileError.noAudioTrack(fileName: name) }

        let basic = try? await AudioFile.streamDescription(of: track)
        let sampleRate = basic?.mSampleRate ?? 48_000
        let channels = min(2, max(1, Int(basic?.mChannelsPerFrame ?? 1)))

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) }
        catch { throw AudioFileError.unreadable(fileName: name) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw AudioFileError.unreadable(fileName: name) }
        reader.add(output)
        guard reader.startReading() else { throw AudioFileError.unreadable(fileName: name) }

        // The read loop blocks, so it runs on a thread of its own rather than the
        // cooperative pool. See `BlockingWork`.
        nonisolated(unsafe) let reader_ = reader
        nonisolated(unsafe) let output_ = output
        return try await BlockingWork.run("loudness") { cancellation in
            var meter = LoudnessMeter(sampleRate: sampleRate, channels: channels)
            var chunk: [Float] = []
            var read = false
            while let buffer = output_.copyNextSampleBuffer() {
                try cancellation.check()
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let length = CMBlockBufferGetDataLength(block)
                let count = length / MemoryLayout<Float>.size
                if chunk.count < count { chunk = [Float](repeating: 0, count: count) }
                let copied = chunk.withUnsafeMutableBytes { raw in
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: raw.baseAddress!)
                }
                guard copied == kCMBlockBufferNoErr else { continue }
                chunk.withUnsafeBufferPointer { meter.add(interleaved: UnsafeBufferPointer(rebasing: $0[0..<count])) }
                read = true
            }
            if reader_.status == .failed { throw AudioFileError.unreadable(fileName: name) }
            guard read else { throw AudioFileError.empty(fileName: name) }
            return meter.measurement()
        }
    }
}

extension AudioTrack {
    /// This track at the volume that lands `measurement` on `target`.
    ///
    /// ```swift
    /// let measured = try await Loudness.measure(url: musicURL)
    /// let track = AudioTrack(url: musicURL).normalized(from: measured, to: .social)
    /// ```
    ///
    /// Takes a measurement rather than making one, so the expensive part happens once
    /// and where you choose. A gain above 1.0 raises peaks as well as loudness, and
    /// nothing here limits them. Added to kadr in 1.5, from kadr-audio.
    public func normalized(from measurement: LoudnessMeasurement, to target: Loudness.Target) -> AudioTrack {
        volume(Loudness.gain(from: measurement, to: target))
    }
}
