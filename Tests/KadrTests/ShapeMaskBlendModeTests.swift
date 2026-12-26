import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia

/// Tests for the 1.6 layout primitives: ``MaskShape`` / ``ShapeMaskEffect`` and
/// ``BlendMode``.
struct ShapeMaskBlendModeTests {

    private let preset: Preset = .custom(width: 320, height: 320, frameRate: 30, codec: .h264)
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    // MARK: - Helpers

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGSize = CGSize(width: 320, height: 320)) throws -> PlatformImage {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw KadrError.unsupportedFormat("Could not create a bitmap context") }
        context.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        guard let cg = context.makeImage() else { throw KadrError.unsupportedFormat("Could not render the test image") }
        #if canImport(UIKit)
        return PlatformImage(cgImage: cg)
        #else
        return PlatformImage(cgImage: cg, size: size)
        #endif
    }

    /// RGBA of `image` at `point`, in Core Image coordinates.
    private func rgba(of image: CIImage, at point: CGPoint) -> (r: Int, g: Int, b: Int, a: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            image, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]), Int(pixel[3]))
    }

    private func alpha(of image: CIImage, at point: CGPoint) -> Int {
        rgba(of: image, at: point).a
    }

    /// RGB of an exported frame at `seconds`, at `point` given as a fraction of the
    /// frame from its top-left corner.
    private func rgb(of url: URL, at seconds: Double, point: CGPoint = CGPoint(x: 0.5, y: 0.5)) async throws -> (r: Int, g: Int, b: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        let x = min(Int(point.x * CGFloat(image.width)), image.width - 1)
        let y = min(Int(point.y * CGFloat(image.height)), image.height - 1)
        let frame = CIImage(cgImage: image)
        let pixel = rgba(of: frame, at: CGPoint(x: x, y: image.height - 1 - y))
        return (pixel.r, pixel.g, pixel.b)
    }

    private func outputURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString)")
            .appendingPathExtension("mp4")
    }

    private func frame(_ width: CGFloat, _ height: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func context(_ renderSize: CGSize) -> EffectContext {
        EffectContext(time: .zero, compositionTime: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600), renderSize: renderSize)
    }

    // MARK: - Shape masks

    @Test func circleKeepsTheMiddleAndClearsTheCorners() {
        let masked = ShapeMaskEffect(shape: .circle)
            .render(frame(200, 200), context: context(CGSize(width: 200, height: 200)))
        #expect(alpha(of: masked, at: CGPoint(x: 100, y: 100)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 2, y: 2)) == 0)
        #expect(alpha(of: masked, at: CGPoint(x: 197, y: 197)) == 0)
        // The circle touches the edges at their middles.
        #expect(alpha(of: masked, at: CGPoint(x: 3, y: 100)) == 255)
        #expect(masked.extent == CGRect(x: 0, y: 0, width: 200, height: 200))
    }

    /// The shape fits the part of the frame that's on screen: a landscape source in a
    /// square video shows only its middle square, and the circle fits that.
    @Test func shapeFitsTheVisibleWindow() {
        let window = ShapeMaskEffect.visibleWindow(of: CGRect(x: 0, y: 0, width: 400, height: 200), renderSize: CGSize(width: 100, height: 100))
        #expect(window == CGRect(x: 100, y: 0, width: 200, height: 200))

        let masked = ShapeMaskEffect(shape: .circle)
            .render(frame(400, 200), context: context(CGSize(width: 100, height: 100)))
        #expect(alpha(of: masked, at: CGPoint(x: 200, y: 100)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 103, y: 100)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 90, y: 100)) == 0)
        #expect(alpha(of: masked, at: CGPoint(x: 310, y: 100)) == 0)
    }

    @Test func ellipseTouchesAllFourEdges() {
        let masked = ShapeMaskEffect(shape: .ellipse)
            .render(frame(400, 200), context: context(CGSize(width: 400, height: 200)))
        #expect(alpha(of: masked, at: CGPoint(x: 4, y: 100)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 395, y: 100)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 200, y: 3)) == 255)
        #expect(alpha(of: masked, at: CGPoint(x: 4, y: 4)) == 0)
    }

    @Test func roundedRectangleRoundsOnlyTheCorners() {
        let square = ShapeMaskEffect(shape: .rectangle)
            .render(frame(200, 200), context: context(CGSize(width: 200, height: 200)))
        #expect(alpha(of: square, at: CGPoint(x: 1, y: 1)) == 255)

        let rounded = ShapeMaskEffect(shape: .roundedRectangle(cornerRadius: 0.25))
            .render(frame(200, 200), context: context(CGSize(width: 200, height: 200)))
        #expect(alpha(of: rounded, at: CGPoint(x: 3, y: 3)) == 0)
        #expect(alpha(of: rounded, at: CGPoint(x: 100, y: 2)) == 255)
        #expect(alpha(of: rounded, at: CGPoint(x: 100, y: 100)) == 255)
    }

    /// A feather fades the edge inwards and leaves the middle opaque.
    @Test func featherFadesTheEdge() {
        for shape in [MaskShape.circle, .rectangle] {
            let soft = ShapeMaskEffect(shape: shape, feather: 0.2)
                .render(frame(200, 200), context: context(CGSize(width: 200, height: 200)))
            #expect(alpha(of: soft, at: CGPoint(x: 100, y: 100)) == 255, "\(shape)")
            let edge = alpha(of: soft, at: CGPoint(x: 10, y: 100))
            #expect(edge > 0 && edge < 255, "\(shape): edge alpha \(edge)")
            #expect(alpha(of: soft, at: CGPoint(x: 1, y: 100)) < 40, "\(shape)")
        }
    }

    @Test func shapeMaskSavesAndOpens() throws {
        let effect = ShapeMaskEffect(shape: .roundedRectangle(cornerRadius: 0.1), feather: 0.05)
        let data = try JSONEncoder().encode(effect)
        #expect(try JSONDecoder().decode(ShapeMaskEffect.self, from: data) == effect)
        #expect(ShapeMaskEffect.typeID == "kadr.shapeMask")
    }

    @Test func maskModifiersAddTheEffect() throws {
        let video = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov")).mask(.circle, feather: 0.1)
        #expect(video.effects.count == 1)
        #expect(video.effects.first as? ShapeMaskEffect == ShapeMaskEffect(shape: .circle, feather: 0.1))

        let image = ImageClip(try solid(1, 0, 0), duration: 1).mask(.ellipse)
        #expect(image.effects.first as? ShapeMaskEffect == ShapeMaskEffect(shape: .ellipse))
    }

    /// A circle-masked clip over a red one: green in the middle, red in the corners.
    @Test func maskedClipShowsWhatIsBelowOutsideTheShape() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).mask(.circle)
        }
        .preset(preset)
        .export(to: outputURL("shape_mask"))
        defer { try? FileManager.default.removeItem(at: url) }

        let middle = try await rgb(of: url, at: 0.5)
        #expect(middle.g > 200 && middle.r < 60, "middle \(middle)")
        let corner = try await rgb(of: url, at: 0.5, point: CGPoint(x: 0.04, y: 0.04))
        #expect(corner.r > 200 && corner.g < 60, "corner \(corner)")
    }

    // MARK: - Blend modes

    @Test func blenderMixesEachLayerInItsMode() {
        let extent = CGRect(x: 0, y: 0, width: 4, height: 4)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: extent)
        let renderContext = CompositorContext(time: .zero, renderSize: extent.size)
        let point = CGPoint(x: 1, y: 1)

        let over = AlphaCompositeBlender().process(images: [red, green], context: renderContext)
        #expect(rgba(of: over, at: point).r == 0 && rgba(of: over, at: point).g == 255)

        let screen = AlphaCompositeBlender(modes: [nil, .screen]).process(images: [red, green], context: renderContext)
        #expect(rgba(of: screen, at: point).r == 255 && rgba(of: screen, at: point).g == 255)

        let multiply = AlphaCompositeBlender(modes: [nil, .multiply]).process(images: [red, green], context: renderContext)
        #expect(rgba(of: multiply, at: point).r == 0 && rgba(of: multiply, at: point).g == 0)

        // The bottom layer's mode has nothing to mix with.
        let bottom = AlphaCompositeBlender(modes: [.multiply]).process(images: [red], context: renderContext)
        #expect(rgba(of: bottom, at: point).r == 255)
    }

    @Test func everyModeHasACoreImageFilter() {
        for mode in BlendMode.allCases {
            #expect(CIFilter(name: mode.filterName) != nil, "\(mode)")
        }
    }

    @Test func blendModeModifiers() throws {
        let video = VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov")).blendMode(.screen)
        #expect(video.blendMode == .screen)
        #expect(video.blendMode(nil).blendMode == nil)

        // Every ImageClip modifier keeps the mode.
        let image = ImageClip(try solid(1, 0, 0), duration: 1).blendMode(.multiply)
            .opacity(0.5).transform(.identity).id("a").at(time: 1).duration(2.0)
            .background(.black).effect(ShapeMaskEffect(shape: .circle))
            .transformAnimation(nil).opacityAnimation(nil)
        #expect(image.blendMode == .multiply)
        #expect(image.opacity == 0.5)
        #expect(image.startTime?.seconds == 1)
        #expect(image.duration.seconds == 2)

        let track = Track(at: 0) { VideoClip(url: URL(fileURLWithPath: "/tmp/a.mov")) }
            .blendMode(.overlay).opacity(0.5).effect(ShapeMaskEffect(shape: .circle))
        #expect(track.blendMode == .overlay)
    }

    /// Blending needs the compositor; normal doesn't.
    @Test func blendModeRoutesThroughTheCompositor() {
        let base = ImageClip(SampleMedia.image(), duration: 1)
        let screen = Video { base; base.at(time: 0).blendMode(.screen) }
        #expect(CompositionBuilder.route(for: screen.clips, multiInputCompositor: nil) == .multiTrack(inCompositor: true))
        let normal = Video { base; base.at(time: 0).blendMode(.normal) }
        #expect(CompositionBuilder.route(for: normal.clips, multiInputCompositor: nil) == .multiTrack(inCompositor: false))
        let inTrack = Video { base; Track(at: 0) { base.blendMode(.multiply) } }
        #expect(CompositionBuilder.route(for: inTrack.clips, multiInputCompositor: nil) == .multiTrack(inCompositor: true))
    }

    @Test func screenOverRedMakesYellow() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).blendMode(.screen)
        }
        .preset(preset)
        .export(to: outputURL("blend_screen"))
        defer { try? FileManager.default.removeItem(at: url) }

        let pixel = try await rgb(of: url, at: 0.5)
        #expect(pixel.r > 200 && pixel.g > 200 && pixel.b < 60, "\(pixel)")
    }

    @Test func multiplyGreenOverRedMakesBlack() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).blendMode(.multiply)
        }
        .preset(preset)
        .export(to: outputURL("blend_multiply"))
        defer { try? FileManager.default.removeItem(at: url) }

        // Near black. The sources are encoded before they're mixed, so the pure
        // colours aren't quite pure: CI measures about (54, 35, 0), where drawing
        // over would give green and screen yellow.
        let pixel = try await rgb(of: url, at: 0.5)
        #expect(pixel.r < 80 && pixel.g < 80, "\(pixel)")
    }

    /// A Track's mode applies to its clips, including inside a run with transitions,
    /// which the compositor draws as one layer; a clip's own mode wins.
    @Test(arguments: [false, true])
    func trackModeAppliesToItsClips(withTransition: Bool) async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 2)
            if withTransition {
                Track(at: 0) {
                    ImageClip(green, duration: 1.25)
                    Transition.dissolve(duration: 0.5)
                    ImageClip(green, duration: 1.25).blendMode(.multiply)
                }
                .blendMode(.screen)
            } else {
                Track(at: 0) {
                    ImageClip(green, duration: 1)
                    ImageClip(green, duration: 1).blendMode(.multiply)
                }
                .blendMode(.screen)
            }
        }
        .preset(preset)
        .export(to: outputURL("blend_track"))
        defer { try? FileManager.default.removeItem(at: url) }

        let first = try await rgb(of: url, at: 0.3)
        #expect(first.r > 200 && first.g > 200, "screen: \(first)")
        let second = try await rgb(of: url, at: 1.7)
        #expect(second.r < 80 && second.g < 80, "multiply: \(second)")
    }

    /// A video's ``MultiInputCompositor`` replaces kadr's blending.
    @Test func customCompositorIgnoresBlendModes() async throws {
        let red = try solid(1, 0, 0), green = try solid(0, 1, 0)
        let url = try await Video {
            ImageClip(red, duration: 1)
            ImageClip(green, duration: 1).at(time: 0).blendMode(.screen)
        }
        .compositor { images, context in
            images.dropFirst().reduce(images.first ?? .empty()) { $1.composited(over: $0) }
        }
        .preset(preset)
        .export(to: outputURL("blend_custom"))
        defer { try? FileManager.default.removeItem(at: url) }

        let pixel = try await rgb(of: url, at: 0.5)
        #expect(pixel.g > 200 && pixel.r < 60, "\(pixel)")
    }
}
