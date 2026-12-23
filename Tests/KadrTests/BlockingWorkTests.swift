import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreImage
import CoreMedia

/// Tests for blocking reads off the cooperative pool (kadr-0ed) and the segmented
/// reverse.
struct BlockingWorkTests {

    /// More blocking jobs than there are cores, each waiting until all have started.
    /// On the cooperative pool, which has a thread per core, the last ones would never
    /// start and the first would wait for ever. Each job gets a thread of its own, so
    /// they all finish.
    @Test func blockingJobsDontStarveEachOther() async throws {
        final class Gate: @unchecked Sendable {
            let lock = NSCondition()
            var started = 0
        }
        let gate = Gate()
        let count = ProcessInfo.processInfo.activeProcessorCount * 2 + 4
        let finished = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<count {
                group.addTask {
                    try await BlockingWork.run("test") { _ in
                        gate.lock.lock()
                        gate.started += 1
                        gate.lock.broadcast()
                        let deadline = Date().addingTimeInterval(20)
                        while gate.started < count {
                            guard gate.lock.wait(until: deadline) else { break }
                        }
                        let all = gate.started >= count
                        gate.lock.unlock()
                        return all
                    }
                }
            }
            return try await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        #expect(finished == count)
    }

    /// Limited: if cancellation didn't reach the work, it would loop for ever.
    @Test(.timeLimit(.minutes(1))) func blockingWorkSeesCancellation() async throws {
        let task = Task {
            try await BlockingWork.run("test") { cancellation in
                while true {
                    try cancellation.check()
                    Thread.sleep(forTimeInterval: 0.005)
                }
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: - Reverse

    /// Red for a second, green for a second, blue for half a second.
    private struct Bands: RenderableClip, ClipFrameSource {
        var duration: CMTime { CMTime(value: 5, timescale: 2) }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            let color: CIColor = time.seconds < 1 ? .red : time.seconds < 2 ? .green : .blue
            return CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 36))
        }
    }

    private func frameCount(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        while output.copyNextSampleBuffer() != nil { count += 1 }
        return count
    }

    private func colour(of url: URL, at seconds: Double) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// A clip longer than a segment comes back reversed, every frame once: none lost
    /// or doubled where the segments meet.
    @Test func reversingInSegmentsKeepsEveryFrameInOrder() async throws {
        let source = try await Video { Bands() }
            .preset(.custom(width: 64, height: 36, frameRate: 30, codec: .h264))
            .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("bands_\(UUID().uuidString).mp4"))
        defer { try? FileManager.default.removeItem(at: source) }
        let reversed = try await ReverseProcessor.reverse(videoAt: source)
        defer { try? FileManager.default.removeItem(at: reversed) }

        let before = try await frameCount(source), after = try await frameCount(reversed)
        #expect(after == before, "\(before) frames in, \(after) out")

        let start = try await colour(of: reversed, at: 0.2)
        let middle = try await colour(of: reversed, at: 1.0)
        let end = try await colour(of: reversed, at: 2.3)
        #expect(start.b > 200 && start.r < 60, "blue first: \(start)")
        #expect(middle.g > 200 && middle.r < 60, "green in the middle: \(middle)")
        #expect(end.r > 200 && end.g < 60, "red last: \(end)")
    }
}
