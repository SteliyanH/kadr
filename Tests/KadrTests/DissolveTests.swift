import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreImage

/// A dissolve is a linear mix of its two clips: no dip in brightness halfway (kadr-kev).
struct DissolveTests {

    private let preset: Preset = .custom(width: 160, height: 90, frameRate: 30, codec: .h264)

    private struct Solid: RenderableClip, ClipFrameSource {
        let color: CIColor
        var duration: CMTime { CMTime(value: 2, timescale: 1) }
        func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource { self }
        func frame(at time: CMTime, context: EffectContext) -> CIImage {
            CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 90))
        }
    }

    private func movie(_ color: CIColor) async throws -> URL {
        try await Video { Solid(color: color) }.preset(preset)
            .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("solid_\(UUID().uuidString).mp4"))
    }

    private func rgb(of url: URL, at seconds: Double) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    enum Route: String, CaseIterable { case builtIn, compositor, track }

    /// Red into red, then red into blue, a dissolve a second long from 1 s to 2 s.
    private func dissolves(_ route: Route) async throws -> (same: URL, mixed: URL) {
        let red = try await movie(.red), blue = try await movie(.blue)
        func video(_ a: URL, _ b: URL) -> Video {
            switch route {
            case .builtIn:
                return Video { VideoClip(url: a); Transition.dissolve(duration: 1); VideoClip(url: b) }
            case .compositor:
                // A video effect sends the chain through kadr's compositor.
                struct Nothing: VideoEffect, VideoEffectRenderer {
                    func render(_ image: CIImage, context: EffectContext) -> CIImage { image }
                }
                return Video { VideoClip(url: a); Transition.dissolve(duration: 1); VideoClip(url: b) }.effect(Nothing())
            case .track:
                return Video { Track(at: 0) { VideoClip(url: a); Transition.dissolve(duration: 1); VideoClip(url: b) } }
            }
        }
        let same = try await video(red, red).preset(preset)
            .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("same_\(UUID().uuidString).mp4"))
        let mixed = try await video(red, blue).preset(preset)
            .export(to: FileManager.default.temporaryDirectory.appendingPathComponent("mixed_\(UUID().uuidString).mp4"))
        return (same, mixed)
    }

    @Test(arguments: Route.allCases)
    func aDissolveDoesntDip(_ route: Route) async throws {
        let (same, mixed) = try await dissolves(route)
        defer { try? FileManager.default.removeItem(at: same); try? FileManager.default.removeItem(at: mixed) }

        let halfway = try await rgb(of: same, at: 1.5)
        #expect(halfway.r > 240, "red into red stays red: \(halfway)")

        let mix = try await rgb(of: mixed, at: 1.5)
        #expect(abs(mix.r - 128) < 25 && abs(mix.b - 128) < 25, "half red, half blue: \(mix)")
        let quarter = try await rgb(of: mixed, at: 1.25)
        #expect(quarter.r > quarter.b && quarter.r + quarter.b > 225, "mostly red, not darker: \(quarter)")
    }
}
