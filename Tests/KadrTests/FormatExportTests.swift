import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import ImageIO
import UniformTypeIdentifiers

/// Tests for 1.6's export formats: audio-only, animated images and image sequences.
struct FormatExportTests {

    private let preset: Preset = .custom(width: 160, height: 90, frameRate: 30, codec: .h264)
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    private func stripes(_ colors: [(CGFloat, CGFloat, CGFloat)], size: CGSize = CGSize(width: 320, height: 180)) throws -> PlatformImage {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw KadrError.unsupportedFormat("Could not create a bitmap context") }
        let width = size.width / CGFloat(colors.count)
        for (index, color) in colors.enumerated() {
            context.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: CGFloat(index) * width, y: 0, width: width, height: size.height))
        }
        guard let cg = context.makeImage() else { throw KadrError.unsupportedFormat("Could not render the test image") }
        #if canImport(UIKit)
        return PlatformImage(cgImage: cg)
        #else
        return PlatformImage(cgImage: cg, size: size)
        #endif
    }

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) throws -> PlatformImage {
        try stripes([(r, g, b)])
    }

    /// Red for a second, then blue for a second.
    private func redThenBlue() throws -> Video {
        let red = try solid(1, 0, 0), blue = try solid(0, 0, 1)
        return Video {
            ImageClip(red, duration: 1)
            ImageClip(blue, duration: 1)
        }
        .preset(preset)
    }

    private func temporary(_ name: String, _ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(name)_\(UUID().uuidString).\(ext)")
    }

    /// RGB of `image` at a point given as a fraction of it from its top-left corner.
    private func rgb(of image: CGImage, _ x: CGFloat = 0.5, _ y: CGFloat = 0.5) -> (r: Int, g: Int, b: Int) {
        let px = min(Int(x * CGFloat(image.width)), image.width - 1)
        let py = min(Int(y * CGFloat(image.height)), image.height - 1)
        var pixel = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: px, y: image.height - 1 - py, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func isRed(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.r > 200 && c.g < 60 && c.b < 60 }
    private func isGreen(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.g > 200 && c.r < 60 && c.b < 60 }
    private func isBlue(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.b > 200 && c.r < 60 && c.g < 60 }

    private func writeTone(seconds: Double) throws -> URL {
        let url = temporary("tone", "wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for n in 0..<Int(frames) {
            buffer.floatChannelData![0][n] = Float(0.3 * sin(2 * .pi * 440 * Double(n) / 44_100))
        }
        try file.write(from: buffer)
        return url
    }

    // MARK: - Frame times

    @Test func frameTimesCoverTheVideo() {
        #expect(FormatExport.frameTimes(duration: CMTime(seconds: 1, preferredTimescale: 600), frameRate: 15).count == 15)
        #expect(FormatExport.frameTimes(duration: CMTime(seconds: 1.05, preferredTimescale: 600), frameRate: 10).count == 11)
        #expect(FormatExport.frameTimes(duration: .zero, frameRate: 10).isEmpty)
        let times = FormatExport.frameTimes(duration: CMTime(seconds: 2, preferredTimescale: 600), frameRate: 4)
        #expect(times.map(\.seconds) == [0, 0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75])
    }

    // MARK: - Audio

    @Test func audioIsExportedAlone() async throws {
        let tone = try writeTone(seconds: 3)
        defer { try? FileManager.default.removeItem(at: tone) }
        let url = try await redThenBlue().audio(url: tone).exportAudio(to: temporary("audio", "m4a"))
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).isEmpty)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        let seconds = try await asset.load(.duration).seconds
        #expect(abs(seconds - 2) < 0.1, "as long as the video, not the 3 s tone: \(seconds)")
    }

    @Test func aSilentVideoHasNoAudioToExport() async throws {
        await #expect(throws: KadrError.self) {
            try await redThenBlue().exportAudio(to: temporary("silent", "m4a"))
        }
    }

    // MARK: - Animated images

    @Test func aGIFHasAFramePerTickThatLoops() async throws {
        let url = try await redThenBlue().exportAnimatedImage(to: temporary("anim", "gif"), frameRate: 10)
        defer { try? FileManager.default.removeItem(at: url) }

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.gif.identifier)
        #expect(CGImageSourceGetCount(source) == 20)

        let file = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = file?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        #expect(gif?[kCGImagePropertyGIFLoopCount] as? Int == 0)
        let frame = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let delay = (frame?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFDelayTime] as? Double
        #expect(abs((delay ?? 0) - 0.1) < 0.005)

        let first = try #require(CGImageSourceCreateImageAtIndex(source, 2, nil))
        let last = try #require(CGImageSourceCreateImageAtIndex(source, 17, nil))
        #expect(first.width == 160 && first.height == 90)
        #expect(isRed(rgb(of: first)), "\(rgb(of: first))")
        // A GIF's 256-colour palette moves pure blue a little: (30, 60, 247) on macOS 27.
        let blue = rgb(of: last)
        #expect(blue.b > 200 && blue.r < 80 && blue.g < 90, "\(blue)")
    }

    @Test func anAnimatedPNGPlaysTwice() async throws {
        let url = try await redThenBlue()
            .exportAnimatedImage(to: temporary("anim", "png"), format: .png, frameRate: 5, loopCount: 2)
        defer { try? FileManager.default.removeItem(at: url) }

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        #expect(CGImageSourceGetCount(source) == 10)
        let file = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let png = file?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        #expect(png?[kCGImagePropertyAPNGLoopCount] as? Int == 2)
        let last = try #require(CGImageSourceCreateImageAtIndex(source, 9, nil))
        #expect(isBlue(rgb(of: last)), "\(rgb(of: last))")
    }

    // MARK: - Image sequences

    @Test func framesAreWrittenInOrder() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("frames_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try await redThenBlue().exportFrames(to: directory, format: .jpeg(quality: 0.8), frameRate: 2)

        #expect(urls.map(\.lastPathComponent) == ["frame_00000.jpg", "frame_00001.jpg", "frame_00002.jpg", "frame_00003.jpg"])
        func image(_ url: URL) throws -> CGImage {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        #expect(isRed(rgb(of: try image(urls[1]))))
        #expect(isBlue(rgb(of: try image(urls[3]))))
    }

    @Test func framesDefaultToEveryFrame() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("frames_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try await redThenBlue().exportFrames(to: directory)
        #expect(urls.count == 60)
        #expect(urls.first?.pathExtension == "png")
    }

    /// The frames are the export's: overlays are drawn in.
    @Test func framesIncludeOverlays() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("frames_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let green = try stripes([(0, 1, 0)], size: CGSize(width: 40, height: 40))
        let urls = try await redThenBlue()
            .overlay(ImageOverlay(green).position(.normalized(x: 0, y: 0)).anchor(.topLeft).size(.pixels(width: 40, height: 40)))
            .exportFrames(to: directory, frameRate: 1)
        let source = try #require(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        let frame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(isGreen(rgb(of: frame, 0.05, 0.1)), "\(rgb(of: frame, 0.05, 0.1))")
        #expect(isRed(rgb(of: frame, 0.75, 0.75)))
    }
}
