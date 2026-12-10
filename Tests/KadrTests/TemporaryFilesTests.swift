import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import Kadr
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Files a build writes for its composition live as long as the composition.
@Suite(.serialized)
struct TemporaryFilesTests {

    private let preset: Preset = .custom(width: 64, height: 64, frameRate: 30, codec: .h264)

    private var image: PlatformImage {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        #if canImport(AppKit)
        return NSImage(cgImage: context.makeImage()!, size: NSSize(width: 64, height: 64))
        #else
        return UIImage(cgImage: context.makeImage()!)
        #endif
    }

    @Test func anImageClipsMovieOutlivesTheBuild() async throws {
        let result = try await CompositionBuilder.build(
            from: [ImageClip(image, duration: 0.5), ImageClip(image, duration: 0.5)],
            audioTracks: [], preset: preset
        )
        let files = try #require(TemporaryFiles.attached(to: result.composition))
        #expect(files.urls.count == 2)
        #expect(files.urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func releasedFilesAreDeleted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kadr-temporary-\(UUID().uuidString)")
        try Data([1]).write(to: url)
        do {
            let files = TemporaryFiles()
            files.add(url)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aBuildOutsideACollectorKeepsItsOwn() async throws {
        let outer = TemporaryFiles()
        let result = try await TemporaryFiles.$current.withValue(outer) {
            try await CompositionBuilder.build(from: [ImageClip(image, duration: 0.5), ImageClip(image, duration: 0.5)], audioTracks: [], preset: preset)
        }
        #expect(outer.urls.isEmpty)
        #expect(TemporaryFiles.attached(to: result.composition)?.urls.count == 2)
    }
}
