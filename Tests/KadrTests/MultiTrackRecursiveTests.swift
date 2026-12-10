import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreMedia

/// Tier 4c tests — `Track {}` blocks containing transitions and / or nested Tracks.
/// A Track that holds Tracks is pre-rendered to a temp `.mp4` and inserted as a single
/// piece on the parent's parallel video track. Since 1.5 a chain or Track with
/// transitions is drawn by the compositor from two tracks instead (`TransitionGroup`,
/// covered in `TransitionGroupTests`).
///
/// Pre-render is a real `AVAssetExportSession` round-trip — these tests therefore exercise
/// the full export pipeline for the inner Track. Treat them as integration tests; they
/// take longer than the structural ones in `MultiTrackEngineTests`.
struct MultiTrackRecursiveTests {

    private let preset: Preset = .auto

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
        guard let image = PlatformImage(contentsOfFile: url.path) else { throw KadrError.invalidURL(url) }
        return image
        #elseif canImport(AppKit)
        guard let image = PlatformImage(contentsOf: url) else { throw KadrError.invalidURL(url) }
        return image
        #endif
    }

    @Test func trackWithTransitionComposes() async throws {
        // Track with a transition inside — laid out on two tracks of its own, drawn as
        // one layer by the compositor.
        // Uses real video clips because the pre-render goes through AVAssetExportSession,
        // which rejects synthetic image-only compositions (-11838 "media not supported").
        let videoURL = try loadTestVideoURL()
        let img = try loadTestImage()
        let result = try await CompositionBuilder.build(
            from: [
                ImageClip(img, duration: 4.0),                            // chain (parent)
                Track(at: 0.5) {                                          // Track w/ transition
                    VideoClip(url: videoURL).trimmed(to: 0...1)
                    Kadr.Transition.dissolve(duration: 0.3)
                    VideoClip(url: videoURL).trimmed(to: 1...2)
                },
            ],
            audioTracks: [],
            preset: preset
        )
        // The chain's track, and the Track's two.
        let videoTracks = result.composition.tracks(withMediaType: .video)
        #expect(videoTracks.count == 3)
        let instruction = result.videoComposition?.instructions.first as? KadrVideoCompositionInstruction
        #expect(instruction?.transitionGroups.count == 1)
    }

    @Test func transitionsInChainAlongsideMultiTrack() async throws {
        // v0.7 Tier 1 — chain has a transition AND multi-track parallel content is
        // present. Previously this combination threw KadrError.notYetImplemented.
        // v0.7 pre-rendered the chain; since 1.5 the compositor draws it from two tracks.
        let videoURL = try loadTestVideoURL()
        let result = try await CompositionBuilder.build(
            from: [
                VideoClip(url: videoURL).trimmed(to: 0...1),         // chain
                Kadr.Transition.dissolve(duration: 0.3),
                VideoClip(url: videoURL).trimmed(to: 1...2),
                VideoClip(url: videoURL).trimmed(to: 0...1).at(time: 4.0),  // free-floater
            ],
            audioTracks: [],
            preset: preset
        )
        // The chain's two tracks, and the free-floater's.
        let videoTracks = result.composition.tracks(withMediaType: .video)
        #expect(videoTracks.count == 3)
        // Total duration spans through the floater's tail (t=4s + 1s = 5s).
        let inst = result.videoComposition?.instructions.first as? AVMutableVideoCompositionInstruction
        #expect(inst != nil)
        let totalSec = CMTimeGetSeconds(inst!.timeRange.duration)
        #expect(totalSec >= 4.99 && totalSec <= 5.01)
    }

    @Test func nestedTrackPreRendersAndComposes() async throws {
        // Nested Track — outer Track contains an inner Track. The outer triggers
        // pre-rendering because its clips contain another Track.
        let videoURL = try loadTestVideoURL()
        let img = try loadTestImage()
        let result = try await CompositionBuilder.build(
            from: [
                ImageClip(img, duration: 4.0),
                Track(at: 0) {
                    Track(at: 0) {
                        VideoClip(url: videoURL).trimmed(to: 0...1)
                    }
                    VideoClip(url: videoURL).trimmed(to: 1...2)
                },
            ],
            audioTracks: [],
            preset: preset
        )
        let videoTracks = result.composition.tracks(withMediaType: .video)
        #expect(videoTracks.count == 2)
    }

    @Test func pureMediaTrackUsesFastPath() async throws {
        // A Track with only media clips (no transitions, no nested Tracks) doesn't
        // trigger pre-render — it uses the existing Tier 4a sequential-insert path.
        // We can't observe the path directly, but composition shape is the same.
        let img = try loadTestImage()
        let result = try await CompositionBuilder.build(
            from: [
                ImageClip(img, duration: 2.0),
                Track(at: 0.5) {
                    ImageClip(img, duration: 1.0)
                    ImageClip(img, duration: 1.0)
                },
            ],
            audioTracks: [],
            preset: preset
        )
        let videoTracks = result.composition.tracks(withMediaType: .video)
        #expect(videoTracks.count == 2)
    }
}
