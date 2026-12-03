import Testing
import Foundation
@testable import Kadr
import AVFoundation
import CoreGraphics
import CoreMedia
import VideoToolbox

/// `Video.diagnose()`: one fixture per check, each a movie written with exactly the
/// property it checks (60 fps, uneven frame times, HLG tags, a shape), and an
/// assertion on `kind` and `severity`, which are stable, never on the wording.
struct DiagnoseTests {

    /// The export the fixtures are measured against: 30 fps, landscape, the fixtures' shape.
    private let preset: Preset = .custom(width: 160, height: 96, frameRate: 30, codec: .h264)

    // MARK: - Fixtures

    /// A movie of `width`×`height` frames at `times`, black. With `hlg`, 10-bit HEVC
    /// tagged BT.2020 / HLG, as an iPhone records HDR.
    private func movie(times: [Double], width: Int = 160, height: Int = 96, hlg: Bool = false) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("diagnose_\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: hlg ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        if hlg {
            settings[AVVideoCompressionPropertiesKey] = [
                kVTCompressionPropertyKey_ProfileLevel as String: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            ]
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: hlg ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? KadrError.unsupportedFormat("Could not write the fixture") }
        writer.startSession(atSourceTime: .zero)
        for time in times {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var made: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
            guard let buffer = made else { throw KadrError.unsupportedFormat("Could not create a pixel buffer") }
            if hlg {
                CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            }
            // Rounded: CMTime(seconds:preferredTimescale:) truncates, and a stride of
            // 1/60 s truncated to 1/600 s ticks alternates 9 and 11 ticks: a variable
            // frame rate, which diagnose() rightly reports.
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue((time * 600).rounded()), timescale: 600)) else {
                throw writer.error ?? KadrError.unsupportedFormat("Could not write the fixture")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private func frames(fps: Double, seconds: Double = 1) -> [Double] {
        stride(from: 0, to: seconds - 1e-9, by: 1 / fps).map { $0 }
    }

    /// Frames 1/30 s apart for half a second, then 1/15 s apart: 30 fps that drops to 15.
    private var variableFrames: [Double] {
        frames(fps: 30, seconds: 0.5) + stride(from: 0.5, to: 1.5 - 1e-9, by: 1.0 / 15).map { $0 }
    }

    private func kinds(_ diagnostics: [Diagnostic]) -> [Diagnostic.Kind] { diagnostics.map(\.kind) }

    /// Expects `video` to have nothing to report, printing what it found if it does.
    private func expectNothing(_ video: Video, sourceLocation: SourceLocation = #_sourceLocation) async {
        let found = await video.diagnose(onIOSSimulator: false)
        #expect(found.isEmpty, "\(found.map(\.description))", sourceLocation: sourceLocation)
    }

    // MARK: - Clean

    @Test func cleanCompositionReportsNothing() async throws {
        let clip = try await movie(times: frames(fps: 30))
        let video = Video {
            VideoClip(url: clip)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: clip).trimmed(to: 0...0.5)
        }.preset(preset)
        await expectNothing(video)
    }

    // MARK: - Each check

    @Test func missingFile() async throws {
        let video = Video { VideoClip(url: URL(fileURLWithPath: "/nonexistent/clip.mov")) }.preset(preset)
        let diagnostics = await video.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.unreadableSource])
        #expect(diagnostics.first?.severity == .error)
        #expect(diagnostics.first?.clip == ClipReference(id: nil, path: [0]))
    }

    @Test func remoteURL() async throws {
        let video = Video { VideoClip(url: URL(string: "https://example.com/clip.mov")!) }.preset(preset)
        #expect(kinds(await video.diagnose(onIOSSimulator: false)) == [.unreadableSource])
    }

    @Test func audioOnlyFile() async throws {
        let wav = try #require(Bundle.module.url(forResource: "sample", withExtension: "wav"))
        let video = Video { VideoClip(url: wav) }.preset(preset)
        let diagnostics = await video.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.unreadableSource])
        #expect(diagnostics.first?.message.contains("no video track") == true)
    }

    @Test func notAMovie() async throws {
        let text = FileManager.default.temporaryDirectory.appendingPathComponent("diagnose_\(UUID().uuidString).mov")
        try Data("not a movie".utf8).write(to: text)
        let video = Video { VideoClip(url: text) }.preset(preset)
        #expect(kinds(await video.diagnose(onIOSSimulator: false)) == [.unreadableSource])
    }

    @Test func overlaysOnTheSimulator() async throws {
        let clip = try await movie(times: frames(fps: 30))
        let video = Video { VideoClip(url: clip) }.preset(preset).overlay(TextOverlay("Hi"))
        let simulator = await video.diagnose(onIOSSimulator: true)
        #expect(kinds(simulator) == [.overlaysOnSimulator])
        #expect(simulator.first?.severity == .error)
        #expect(simulator.first?.clip == nil)
        await expectNothing(video)
    }

    @Test func sixtyFPSSourceInAThirtyFPSExport() async throws {
        let clip = try await movie(times: frames(fps: 60))
        let diagnostics = await Video { VideoClip(url: clip) }.preset(preset).diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.frameRateDowngrade], "\(diagnostics.map(\.description))")
        #expect(diagnostics.first?.severity == .warning)
        #expect(diagnostics.first?.fix?.contains("frameRate: 60") == true)
    }

    @Test func sixtyFPSAtHalfSpeedFitsThirty() async throws {
        let clip = try await movie(times: frames(fps: 60))
        let video = Video { VideoClip(url: clip).trimmed(to: 0...0.5).speed(0.5) }.preset(preset)
        await expectNothing(video)
    }

    @Test func sixtyFPSInASixtyFPSExport() async throws {
        let clip = try await movie(times: frames(fps: 60))
        let sixty: Preset = .custom(width: 160, height: 96, frameRate: 60, codec: .h264)
        await expectNothing(Video { VideoClip(url: clip) }.preset(sixty))
    }

    @Test func variableFrameRate() async throws {
        let clip = try await movie(times: variableFrames)
        let diagnostics = await Video { VideoClip(url: clip) }.preset(preset).diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.variableFrameRate])
        #expect(diagnostics.first?.severity == .warning)
    }

    @Test func oneShortLastFrameIsNotVariable() {
        // A constant 30 fps whose last frame is cut short, as an edit can leave it.
        let times = frames(fps: 30) + [1.0 - 1.0 / 30 + 0.005]
        let timing = SourceFacts.frameTiming(presentationTimes: times)
        #expect(timing?.isVariable == false)
    }

    @Test func hlgSource() async throws {
        let clip = try await movie(times: frames(fps: 30), hlg: true)
        let diagnostics = await Video { VideoClip(url: clip) }.preset(preset).diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.hdrToSDR])
        #expect(diagnostics.first?.message.contains("HLG") == true)
    }

    @Test func compositorOnOneTrackWithTransitionsIsIgnored() async throws {
        let clip = try await movie(times: frames(fps: 30))
        let chain = Video {
            VideoClip(url: clip)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: clip)
        }.preset(preset).compositor { images, _ in images[0] }
        let diagnostics = await chain.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.ignoredCompositor])
        #expect(diagnostics.first?.severity == .warning)

        // Since 1.5 a single track without transitions runs it.
        await expectNothing(Video { VideoClip(url: clip) }.preset(preset).compositor { images, _ in images[0] })

        let layered = Video {
            VideoClip(url: clip)
            VideoClip(url: clip).trimmed(to: 0...0.5).at(time: 0.25)
        }.preset(preset).compositor { images, _ in images[0] }
        await expectNothing(layered)
    }

    @Test func differentShapeIsCropped() async throws {
        let clip = try await movie(times: frames(fps: 30))     // 160×96, landscape
        let portrait: Preset = .custom(width: 96, height: 160, frameRate: 30, codec: .h264)
        let diagnostics = await Video { VideoClip(url: clip) }.preset(portrait).diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.aspectFillCrop])
        #expect(diagnostics.first?.severity == .info)

        // Laid out by hand: the crop is deliberate.
        let placed = Video { VideoClip(url: clip).transform(Transform(scale: 0.6)) }.preset(portrait)
        await expectNothing(placed)
    }

    @Test func nearlyTheSameShapeIsNotReported() async throws {
        let clip = try await movie(times: frames(fps: 30), width: 160, height: 90)   // 16:9 against 5:3
        await expectNothing(Video { VideoClip(url: clip) }.preset(preset))
    }

    @Test func filtersArePreRenderedOnlyNextToTransitions() async throws {
        let clip = try await movie(times: frames(fps: 30))
        let chain = Video {
            VideoClip(url: clip).filter(.mono)
            Transition.dissolve(duration: 0.25)
            VideoClip(url: clip)
        }.preset(preset)
        let diagnostics = await chain.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.filterPreRender])
        #expect(diagnostics.first?.severity == .info)
        #expect(diagnostics.first?.fix == nil)

        // Since 1.5 the compositor runs them everywhere else.
        await expectNothing(Video { VideoClip(url: clip).filter(.mono) }.preset(preset))
        await expectNothing(Video {
            VideoClip(url: clip)
            Track(at: 0.25) { VideoClip(url: clip).filter(.mono) }
        }.preset(preset))

        // A Track with a transition is built on its own, on the transitions route.
        let track = await Video {
            VideoClip(url: clip)
            Track(at: 0.25) {
                VideoClip(url: clip).trimmed(to: 0...0.5).filter(.mono)
                Transition.dissolve(duration: 0.1)
                VideoClip(url: clip).trimmed(to: 0...0.5)
            }
        }.preset(preset).diagnose(onIOSSimulator: false)
        #expect(track.map(\.clip?.path) == [[1, 0]])
    }

    // MARK: - Shape of the result

    @Test func sortedWorstFirstThenInBuilderOrder() async throws {
        let sixty = try await movie(times: frames(fps: 60))
        let clean = try await movie(times: frames(fps: 30))
        let video = Video {
            VideoClip(url: clean).trimmed(to: 0...0.5).filter(.mono)     // [0] info: pre-rendered
            Transition.dissolve(duration: 0.1)                           // [1]
            VideoClip(url: sixty)                                        // [2] warning
            Track(at: 0.5) {
                VideoClip(url: clean)
                VideoClip(url: URL(fileURLWithPath: "/nonexistent/b.mov")).id("b")   // [3, 1] error
            }
        }.preset(preset)
        let diagnostics = await video.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.unreadableSource, .frameRateDowngrade, .filterPreRender])
        #expect(diagnostics.map(\.clip?.path) == [[3, 1], [2], [0]])
        #expect(diagnostics.first?.clip?.description == "\"b\" [3].clips[1]")
    }

    @Test func aSourceIsReportedOncePerCheck() async throws {
        let sixty = try await movie(times: frames(fps: 60))
        let video = Video {
            VideoClip(url: sixty).trimmed(to: 0...0.5)
            VideoClip(url: sixty).trimmed(to: 0.5...1)
        }.preset(preset)
        let diagnostics = await video.diagnose(onIOSSimulator: false)
        #expect(kinds(diagnostics) == [.frameRateDowngrade])
        #expect(diagnostics.first?.clip?.path == [0])
    }

    @Test func descriptionIsOneLine() {
        let diagnostic = Diagnostic(
            kind: .frameRateDowngrade, severity: .warning, message: "It drops frames.",
            fix: "Export at 60.", clip: ClipReference(id: nil, path: [1])
        )
        #expect(diagnostic.description == "warning [frameRateDowngrade] clip [1]: It drops frames. Fix: Export at 60.")
    }

    @Test func publicEntryPointMatchesThisPlatform() async throws {
        let clip = try await movie(times: frames(fps: 30))
        let video = Video { VideoClip(url: clip) }.preset(preset).overlay(TextOverlay("Hi"))
        #expect(await video.diagnose() == video.diagnose(onIOSSimulator: ExportEngine.isIOSSimulator))
    }
}
