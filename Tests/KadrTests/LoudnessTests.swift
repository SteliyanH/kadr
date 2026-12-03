import Testing
import Foundation
@testable import Kadr
import AVFoundation

/// Loudness in core (1.5): BS.1770-4 integrated loudness, checked against the standard's
/// own numbers and EBU Tech 3341's conformance signals, at 48 and 44.1 kHz.
@Suite(.serialized)
struct LoudnessTests {

    /// Interleaved stereo: `segments` of (dBFS, seconds) of a 1 kHz sine, both channels.
    private func sine(_ segments: [(dBFS: Double, seconds: Double)], sampleRate: Double) -> [Float] {
        var samples: [Float] = []
        var n = 0
        for segment in segments {
            let amplitude = pow(10, segment.dBFS / 20)
            for _ in 0..<Int(segment.seconds * sampleRate) {
                let value = Float(amplitude * sin(2 * .pi * 1000 * Double(n) / sampleRate))
                samples.append(value)
                samples.append(value)
                n += 1
            }
        }
        return samples
    }

    // MARK: - The filters

    /// At 48 kHz the designed filters must be the coefficients BS.1770 tabulates.
    @Test func kWeightingAt48kHzIsTheStandardsTable() {
        let (shelf, highPass) = Loudness.kWeighting(sampleRate: 48_000)
        let table = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585]
        let tableHighPass = [1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621]
        for (designed, expected) in zip(shelf + highPass, table + tableHighPass) {
            #expect(abs(designed - expected) < 1e-8, "\(designed) vs \(expected)")
        }
    }

    // MARK: - EBU Tech 3341

    @Test(arguments: [48_000.0, 44_100.0])
    func minus23dBFSSineIsMinus23LUFS(sampleRate: Double) {
        // Tech 3341 case 1: stereo 1 kHz at −23 dBFS for 20 s reads −23.0 ±0.1 LUFS.
        let result = Loudness.integrated(samples: sine([(-23, 20)], sampleRate: sampleRate), sampleRate: sampleRate, channels: 2)
        #expect(abs(result.integratedLUFS + 23) < 0.1, "\(result.integratedLUFS) at \(sampleRate) Hz")
        #expect(!result.isSilent)
    }

    @Test(arguments: [48_000.0, 44_100.0])
    func minus33dBFSSineIsMinus33LUFS(sampleRate: Double) {
        // Tech 3341 case 2.
        let result = Loudness.integrated(samples: sine([(-33, 20)], sampleRate: sampleRate), sampleRate: sampleRate, channels: 2)
        #expect(abs(result.integratedLUFS + 33) < 0.1, "\(result.integratedLUFS) at \(sampleRate) Hz")
    }

    @Test func relativeGateIgnoresTheQuietParts() {
        // Tech 3341 case 3: −36 / −23 / −36 dBFS for 10 / 60 / 10 s reads −23.0 ±0.1.
        let sampleRate = 48_000.0
        let result = Loudness.integrated(
            samples: sine([(-36, 10), (-23, 60), (-36, 10)], sampleRate: sampleRate), sampleRate: sampleRate, channels: 2
        )
        #expect(abs(result.integratedLUFS + 23) < 0.1, "\(result.integratedLUFS)")
    }

    @Test func chunksGiveTheSameResultAsOneBuffer() {
        let sampleRate = 44_100.0
        let samples = sine([(-20, 3)], sampleRate: sampleRate)
        var meter = LoudnessMeter(sampleRate: sampleRate, channels: 2)
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + 2 * 1_001)     // odd-sized chunks, across step boundaries
            samples[start..<end].withUnsafeBufferPointer { meter.add(interleaved: $0) }
            start = end
        }
        let whole = Loudness.integrated(samples: samples, sampleRate: sampleRate, channels: 2)
        #expect(abs(meter.measurement().integratedLUFS - whole.integratedLUFS) < 1e-9)
    }

    // MARK: - Edges

    @Test func silenceIsSilentAndNeedsNoGain() {
        let result = Loudness.integrated(samples: [Float](repeating: 0, count: 96_000), sampleRate: 48_000, channels: 2)
        #expect(result.isSilent)
        #expect(Loudness.gain(from: result, to: .social) == 1)
    }

    @Test func aShortSoundIsNotSilence() {
        let result = Loudness.integrated(samples: sine([(-20, 0.2)], sampleRate: 48_000), sampleRate: 48_000, channels: 2)
        #expect(!result.isSilent)
        #expect(result.integratedLUFS.isFinite)
    }

    @Test func gainAndNormalising() {
        let measured = LoudnessMeasurement(integratedLUFS: -20, isSilent: false)
        #expect(abs(Loudness.gain(from: measured, to: .social) - pow(10, 6.0 / 20)) < 1e-12)
        #expect(Loudness.Target.broadcast.lufs == -23)
        let track = AudioTrack(url: URL(fileURLWithPath: "/tmp/m.m4a")).normalized(from: measured, to: .custom(-26))
        #expect(abs(track.volumeLevel - pow(10, -6.0 / 20)) < 1e-12)
    }

    // MARK: - Files

    private func writeWAV(_ samples: [Float], sampleRate: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loudness_\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = samples.count / 2
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for frame in 0..<frames {
            buffer.floatChannelData![0][frame] = samples[frame * 2]
            buffer.floatChannelData![1][frame] = samples[frame * 2 + 1]
        }
        try file.write(from: buffer)
        return url
    }

    @Test func measuringAFileStreamsIt() async throws {
        let url = try writeWAV(sine([(-23, 20)], sampleRate: 44_100), sampleRate: 44_100)
        let result = try await Loudness.measure(url: url)
        #expect(abs(result.integratedLUFS + 23) < 0.1, "\(result.integratedLUFS)")
    }

    @Test func inspectingFiles() async throws {
        let url = try writeWAV(sine([(-23, 1)], sampleRate: 48_000), sampleRate: 48_000)
        let info = try await AudioFile.inspect(url)
        #expect(info.sampleRate == 48_000)
        #expect(info.channelCount == 2)
        #expect(abs(info.duration.seconds - 1) < 0.01)

        let text = FileManager.default.temporaryDirectory.appendingPathComponent("loudness_\(UUID().uuidString).m4a")
        try Data("not audio".utf8).write(to: text)
        await #expect(throws: AudioFileError.self) { _ = try await AudioFile.inspect(text) }
        await #expect(throws: AudioFileError.self) { _ = try await Loudness.measure(url: text) }
    }
}
