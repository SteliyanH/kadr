import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreMedia

/// Tests for the 1.6 editing sugar: speed-ramp presets, ``KenBurns`` and
/// ``Slideshow``.
struct EditingSugarTests {

    private let url = URL(fileURLWithPath: "/tmp/editing-sugar.mov")

    private func curve(_ speed: Speed) throws -> Animation<Double> {
        guard case .curved(let curve) = speed else {
            Issue.record("expected a curve, got \(speed)")
            throw CancellationError()
        }
        return curve
    }

    private func value(_ curve: Animation<Double>, at seconds: Double) -> Double {
        curve.value(at: CMTime(seconds: seconds, preferredTimescale: 600)) ?? .nan
    }

    // MARK: - Speed presets

    @Test func heroIsNormalAroundASlowMoment() throws {
        let hero = try curve(.hero(at: 3))
        #expect(value(hero, at: 0) == 1.0)
        #expect(value(hero, at: 3) == 0.25)
        #expect(value(hero, at: 10) == 1.0)
    }

    /// A moment near the start must not put keyframes before zero.
    @Test func heroNearTheStartStaysInTheClip() throws {
        let hero = try curve(.hero(at: 0.1))
        #expect(hero.keyframes.allSatisfy { $0.time >= .zero })
        #expect(value(hero, at: 0.1) == 0.25)
    }

    @Test func bulletIsFastAroundASlowMoment() throws {
        let bullet = try curve(.bullet(at: 2))
        #expect(value(bullet, at: 0) == 2.0)
        #expect(value(bullet, at: 2) == 0.25)
        #expect(value(bullet, at: 6) == 2.0)
    }

    @Test func montageAlternatesFastAndSlow() throws {
        let montage = try curve(.montage(over: 8, beats: 4))
        #expect(value(montage, at: 1) == 2.0)
        #expect(value(montage, at: 3) == 0.5)
        #expect(value(montage, at: 5) == 2.0)
        #expect(value(montage, at: 7) == 0.5)
    }

    @Test func montageWithNoBeatsStillHasOne() throws {
        let montage = try curve(.montage(over: 4, beats: 0))
        #expect(value(montage, at: 2) == 2.0)
    }

    @Test func flashInSettlesToNormal() throws {
        let flash = try curve(.flashIn(over: 1))
        #expect(value(flash, at: 0) == 4.0)
        #expect(value(flash, at: 3) == 1.0)
    }

    @Test func flashOutSpeedsUpAtTheEnd() throws {
        let flash = try curve(.flashOut(from: 4, over: 1))
        #expect(value(flash, at: 2) == 1.0)
        #expect(value(flash, at: 6) == 4.0)
    }

    /// A slow-motion preset makes the clip longer than its source; a fast one shorter.
    @Test func presetsChangeTheClipLength() {
        let clip = VideoClip(url: url).trimmed(to: 0...4)
        #expect(clip.speed(.hero(at: 2)).duration.seconds > 4.5)
        #expect(clip.speed(.flashIn()).duration.seconds < 4)
    }

    // MARK: - Ken Burns

    @Test func kenBurnsAnimatesOverTheClip() throws {
        let clip = ImageClip(SampleMedia.image(), duration: 4).kenBurns()
        let animation = try #require(clip.transformAnimation)
        #expect(animation.keyframes.count == 2)
        #expect(animation.keyframes[0].time == .zero)
        #expect(animation.keyframes[1].time.seconds == 4)
        #expect(animation.keyframes[0].value.scale == 1.0)
        #expect(abs(animation.keyframes[1].value.scale - 1.12) < 1e-9)
        #expect(clip.transform == animation.keyframes[0].value)
    }

    @Test func zoomOutReversesZoomIn() {
        let zoomIn = KenBurns.zoomIn(by: 0.2)
        let zoomOut = KenBurns.zoomOut(by: 0.2)
        #expect(zoomIn.from == zoomOut.to)
        #expect(zoomIn.to == zoomOut.from)
    }

    @Test func driftLeftMovesThePictureLeft() {
        let drift = KenBurns.drift(.left, by: 0.1)
        guard case .normalized(let fromX, let fromY) = drift.from.center,
              case .normalized(let toX, let toY) = drift.to.center else {
            Issue.record("expected normalised centres")
            return
        }
        #expect(toX < fromX)
        #expect(fromY == toY)
        // The picture never moves further than the margin its scale gives it.
        #expect(abs(fromX - toX) <= 0.1 + 1e-9)
        #expect(drift.from.scale == 1.1 && drift.to.scale == 1.1)
    }

    @Test func driftUpMovesThePictureUp() {
        let drift = KenBurns.drift(.up)
        guard case .normalized(_, let fromY) = drift.from.center,
              case .normalized(_, let toY) = drift.to.center else {
            Issue.record("expected normalised centres")
            return
        }
        #expect(toY < fromY)
    }

    // MARK: - Slideshow

    private var images: [PlatformImage] {
        (0..<4).map { SampleMedia.image(index: $0, size: CGSize(width: 64, height: 64)) }
    }

    @Test func slideshowWithoutTransitionIsOneClipPerImage() {
        let slideshow = Slideshow(images, every: 2)
        #expect(slideshow.clips.count == 4)
        #expect(slideshow.clips.allSatisfy { $0 is ImageClip && $0.duration.seconds == 2 })
        #expect(Transition.timelineDuration(of: slideshow.clips).seconds == 8)
    }

    /// An overlapping transition lengthens each image so the images still change
    /// every interval.
    @Test func dissolveKeepsTheInterval() {
        let slideshow = Slideshow(images, every: 2).transition(.dissolve(duration: 0.5))
        #expect(slideshow.clips.count == 7)
        #expect(slideshow.clips[1] is Transition)
        let stills = slideshow.clips.compactMap { $0 as? ImageClip }
        #expect(stills.allSatisfy { $0.duration.seconds == 2.5 })
        #expect(Transition.timelineDuration(of: slideshow.clips).seconds == 8.5)
    }

    @Test func fadeDoesNotLengthenTheImages() {
        let slideshow = Slideshow(images, every: 2).transition(.fade(duration: 0.5))
        let stills = slideshow.clips.compactMap { $0 as? ImageClip }
        #expect(stills.allSatisfy { $0.duration.seconds == 2 })
        #expect(Transition.timelineDuration(of: slideshow.clips).seconds == 8)
    }

    @Test func slideshowKenBurnsAlternates() throws {
        let stills = Slideshow(images, every: 2).kenBurns(by: 0.1).clips.compactMap { $0 as? ImageClip }
        let first = try #require(stills[0].transformAnimation)
        let second = try #require(stills[1].transformAnimation)
        #expect(first.keyframes.last!.value.scale > first.keyframes.first!.value.scale)
        #expect(second.keyframes.last!.value.scale < second.keyframes.first!.value.scale)
    }

    @Test func emptySlideshowAddsNothing() {
        #expect(Slideshow([], every: 2).transition(.dissolve(duration: 0.5)).clips.isEmpty)
    }

    @Test func slideshowSplicesIntoTheBuilder() {
        let video = Video {
            ImageClip(SampleMedia.image(), duration: 1)
            Slideshow(images, every: 2)
            ImageClip(SampleMedia.image(), duration: 1)
        }
        #expect(video.clips.count == 6)
        #expect(video.duration.seconds == 10)
    }

    /// The whole sugar set exports: a slideshow with dissolves and moves, and a
    /// clip with a speed preset.
    @Test func slideshowAndPresetExport() async throws {
        let movie = try await SampleMedia.movieFileURL(seconds: 2)
        let video = Video {
            Slideshow(images, every: 1)
                .transition(.dissolve(duration: 0.25))
                .kenBurns()
            VideoClip(url: movie).trimmed(to: 0...2).speed(.hero(at: 1))
        }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("sugar_\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await video.export(to: out)
        let duration = try await AVURLAsset(url: out).load(.duration).seconds
        let expected = video.duration.seconds
        #expect(abs(duration - expected) < 0.2, "exported \(duration)s, expected \(expected)s")
    }
}
