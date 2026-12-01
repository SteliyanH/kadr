import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreMedia

struct TransitionsTests {

    private func testOutputURL(_ name: String = "transition_test") -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString)")
            .appendingPathExtension("mp4")
    }

    private func loadTestVideoURL() throws -> URL {
        guard let url = Bundle.module.url(forResource: "sample", withExtension: "mov") else {
            throw KadrError.invalidURL(URL(fileURLWithPath: "sample.mov"))
        }
        return url
    }

    private func loadTestImage() throws -> PlatformImage {
        guard let url = Bundle.module.url(forResource: "sample", withExtension: "png") else {
            throw KadrError.invalidURL(URL(fileURLWithPath: "sample.png"))
        }
        #if canImport(UIKit)
        guard let image = PlatformImage(contentsOfFile: url.path) else {
            throw KadrError.invalidURL(url)
        }
        return image
        #elseif canImport(AppKit)
        guard let image = PlatformImage(contentsOf: url) else {
            throw KadrError.invalidURL(url)
        }
        return image
        #endif
    }

    // MARK: - Successful fade exports

    @Test func fadeBetweenTwoVideoClips() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("fade_videos")

        let result = try await Video {
            VideoClip(url: videoURL).trimmed(to: 0...3)
            Transition.fade(duration: 0.5)
            VideoClip(url: videoURL).trimmed(to: 0...3)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // fade-through-black: clips do NOT overlap. Total = 3 + 3 = 6.0
        #expect(seconds > 5.5)
        #expect(seconds < 6.5)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func fadeBetweenImageClips() async throws {
        let image = try loadTestImage()
        let outputURL = testOutputURL("fade_images")

        let result = try await Video {
            ImageClip(image, duration: 2.0)
            Transition.fade(duration: 0.5)
            ImageClip(image, duration: 2.0)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // fade-through-black: no overlap. Total = 2 + 2 = 4.0
        #expect(seconds > 3.5)
        #expect(seconds < 4.5)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func fadeAcrossThreeClips() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("fade_three")

        let result = try await Video {
            VideoClip(url: videoURL).trimmed(to: 0...2)
            Transition.fade(duration: 0.4)
            VideoClip(url: videoURL).trimmed(to: 0...2)
            Transition.fade(duration: 0.4)
            VideoClip(url: videoURL).trimmed(to: 0...2)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // fade-through-black: no overlap. Total = 2 + 2 + 2 = 6.0
        #expect(seconds > 5.5)
        #expect(seconds < 6.5)

        try? FileManager.default.removeItem(at: result)
    }

    // MARK: - Dissolve (cross-blend, clips overlap)

    @Test func dissolveBetweenTwoVideoClips() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("dissolve_videos")

        let result = try await Video {
            VideoClip(url: videoURL).trimmed(to: 0...3)
            Transition.dissolve(duration: 0.5)
            VideoClip(url: videoURL).trimmed(to: 0...3)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // Cross-dissolve overlaps by 0.5s. Total = 3 + 3 - 0.5 = 5.5
        #expect(seconds > 5.0)
        #expect(seconds < 6.0)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func dissolveBetweenImageClips() async throws {
        let image = try loadTestImage()
        let outputURL = testOutputURL("dissolve_images")

        let result = try await Video {
            ImageClip(image, duration: 2.0)
            Transition.dissolve(duration: 0.5)
            ImageClip(image, duration: 2.0)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // Cross-dissolve overlap. Total = 2 + 2 - 0.5 = 3.5
        #expect(seconds > 3.0)
        #expect(seconds < 4.0)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func mixedFadeAndDissolve() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("mixed")

        let result = try await Video {
            VideoClip(url: videoURL).trimmed(to: 0...2)
            Transition.fade(duration: 0.4)
            VideoClip(url: videoURL).trimmed(to: 0...2)
            Transition.dissolve(duration: 0.4)
            VideoClip(url: videoURL).trimmed(to: 0...2)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // fade contributes 0 overlap, dissolve contributes 0.4 overlap. Total = 6 - 0.4 = 5.6
        #expect(seconds > 5.1)
        #expect(seconds < 6.1)

        try? FileManager.default.removeItem(at: result)
    }

    // MARK: - Validation

    @Test func transitionAtStartThrows() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("trans_start")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                Transition.fade(duration: 0.5)
                VideoClip(url: videoURL).trimmed(to: 0...3)
            }
            .export(to: outputURL)
        }
    }

    @Test func transitionAtEndThrows() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("trans_end")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                VideoClip(url: videoURL).trimmed(to: 0...3)
                Transition.fade(duration: 0.5)
            }
            .export(to: outputURL)
        }
    }

    @Test func adjacentTransitionsThrow() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("adj_trans")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                VideoClip(url: videoURL).trimmed(to: 0...3)
                Transition.fade(duration: 0.3)
                Transition.fade(duration: 0.3)
                VideoClip(url: videoURL).trimmed(to: 0...3)
            }
            .export(to: outputURL)
        }
    }

    @Test func fadeLongerThanClipThrows() async throws {
        // fade(3.0) → each half is 1.5s; first clip is only 1s, so it doesn't fit
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("fade_too_long")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                VideoClip(url: videoURL).trimmed(to: 0...1)
                Transition.fade(duration: 3.0)
                VideoClip(url: videoURL).trimmed(to: 0...3)
            }
            .export(to: outputURL)
        }
    }

    // MARK: - Slide

    @Test(arguments: [SlideDirection.fromLeft, .fromRight, .fromTop, .fromBottom])
    func slideAllDirections(direction: SlideDirection) async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("slide_\(direction)")

        let result = try await Video {
            VideoClip(url: videoURL).trimmed(to: 0...3)
            Transition.slide(direction: direction, duration: 0.5)
            VideoClip(url: videoURL).trimmed(to: 0...3)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // Slide overlaps like dissolve. Total = 3 + 3 - 0.5 = 5.5
        #expect(seconds > 5.0)
        #expect(seconds < 6.0)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func slideBetweenImageClips() async throws {
        let image = try loadTestImage()
        let outputURL = testOutputURL("slide_images")

        let result = try await Video {
            ImageClip(image, duration: 2.0)
            Transition.slide(direction: .fromRight, duration: 0.4)
            ImageClip(image, duration: 2.0)
        }
        .export(to: outputURL)

        #expect(FileManager.default.fileExists(atPath: result.path))

        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        // 2 + 2 - 0.4 = 3.6
        #expect(seconds > 3.1)
        #expect(seconds < 4.1)

        try? FileManager.default.removeItem(at: result)
    }

    @Test func slideLongerThanClipThrows() async throws {
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("slide_too_long")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                VideoClip(url: videoURL).trimmed(to: 0...1)
                Transition.slide(direction: .fromLeft, duration: 2.0)
                VideoClip(url: videoURL).trimmed(to: 0...3)
            }
            .export(to: outputURL)
        }
    }

    @Test func dissolveLongerThanClipThrows() async throws {
        // dissolve(2.0) needs 2s of overlap on each side; first clip is only 1s
        let videoURL = try loadTestVideoURL()
        let outputURL = testOutputURL("dissolve_too_long")

        await #expect(throws: KadrError.self) {
            _ = try await Video {
                VideoClip(url: videoURL).trimmed(to: 0...1)
                Transition.dissolve(duration: 2.0)
                VideoClip(url: videoURL).trimmed(to: 0...3)
            }
            .export(to: outputURL)
        }
    }
}

/// `Video.duration` is the length of the exported file. Before 1.3.1 it added each
/// transition's duration, so it overstated every video with a transition.
struct TransitionDurationTests {

    private let image = PlatformImage()

    @Test(arguments: [
        (Transition.dissolve(duration: 0.5), 3.5),          // overlaps both clips
        (Transition.slide(direction: .fromLeft, duration: 0.5), 3.5),
        (Transition.fade(duration: 0.5), 4.0),              // to black and back, no overlap
    ])
    func durationFollowsTheEngine(transition: Transition, expected: Double) {
        let video = Video {
            ImageClip(image, duration: 2)
            transition
            ImageClip(image, duration: 2)
        }
        #expect(abs(CMTimeGetSeconds(video.duration) - expected) < 0.001)
    }

    /// A clip on a layer of its own lengthens the video only if it ends later.
    @Test func layeredClipExtendsOnlyPastTheChain() {
        let short = Video {
            ImageClip(image, duration: 3)
            ImageClip(image, duration: 1).at(time: 1)
        }
        let long = Video {
            ImageClip(image, duration: 3)
            ImageClip(image, duration: 4).at(time: 1)
        }
        #expect(abs(CMTimeGetSeconds(short.duration) - 3) < 0.001)
        #expect(abs(CMTimeGetSeconds(long.duration) - 5) < 0.001)
    }

    /// The exported file is as long as `duration` says, for each transition.
    @Test(arguments: [Transition.dissolve(duration: 0.5), .slide(direction: .fromRight, duration: 0.5), .fade(duration: 0.5)])
    func exportMatchesDuration(transition: Transition) async throws {
        let video = Video {
            ImageClip(SampleMedia.image(index: 0, size: CGSize(width: 320, height: 180)), duration: 2)
            transition
            ImageClip(SampleMedia.image(index: 1, size: CGSize(width: 320, height: 180)), duration: 2)
        }
        .preset(.custom(width: 320, height: 180, frameRate: 15, codec: .h264))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("duration_\(UUID().uuidString).mp4")
        let file = try await video.export(to: output)
        defer { try? FileManager.default.removeItem(at: file) }
        let exported = CMTimeGetSeconds(try await AVURLAsset(url: file).load(.duration))
        #expect(abs(exported - CMTimeGetSeconds(video.duration)) < 0.1)
    }

    /// The Cookbook's crossfade recipe: two untrimmed clips and a dissolve. Before
    /// 1.3.1 it compiled and then threw at export.
    @Test func cookbookCrossfadeOfUntrimmedClips() async throws {
        let url = try #require(Bundle.module.url(forResource: "sample", withExtension: "mov"))
        let video = Video {
            VideoClip(url: url)
            Transition.dissolve(duration: 0.75)
            VideoClip(url: url)
        }
        .preset(.custom(width: 320, height: 180, frameRate: 15, codec: .h264))
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("crossfade_\(UUID().uuidString).mp4")
        let file = try await video.export(to: output)
        defer { try? FileManager.default.removeItem(at: file) }
        let exported = CMTimeGetSeconds(try await AVURLAsset(url: file).load(.duration))
        #expect(abs(exported - 19.25) < 0.2)               // 10 + 10 − 0.75
    }
}
