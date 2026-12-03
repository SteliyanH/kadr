import AVFoundation
import CoreMedia
import Foundation

extension Video {

    /// Reports, before rendering, what will make the export differ from what this
    /// composition seems to ask for, each with a fix: a source with more frames a
    /// second than the preset, a variable frame rate, HDR converted to SDR, overlays on
    /// the iOS Simulator, a compositor the engine won't run, a source it can't read.
    ///
    /// ```swift
    /// let problems = await video.diagnose().filter { $0.severity >= .warning }
    /// ```
    ///
    /// Reads only metadata: the clip tree, and each source's tracks, format
    /// descriptions and sample timing. Nothing is decoded, and it never throws: a
    /// source it can't read is itself a diagnostic. Each source file is reported once
    /// per check, at the first clip that uses it.
    ///
    /// Sorted by severity, worst first, then by position in the builder, so `first`
    /// is the worst problem. A composition with nothing to report returns `[]`.
    ///
    /// Added in 1.4.
    public func diagnose() async -> [Diagnostic] {
        await diagnose(onIOSSimulator: ExportEngine.isIOSSimulator)
    }

    /// ``diagnose()`` with the platform as a parameter, so tests can ask about the
    /// iOS Simulator from anywhere.
    internal func diagnose(onIOSSimulator: Bool) async -> [Diagnostic] {
        var found: [(order: [Int], diagnostic: Diagnostic)] = []
        func report(_ diagnostic: Diagnostic) {
            found.append((diagnostic.clip?.path ?? [], diagnostic))
        }

        if onIOSSimulator, !overlays.isEmpty {
            report(Diagnostic(
                kind: .overlaysOnSimulator, severity: .error,
                message: "This Video has overlays, and exporting overlays on the iOS Simulator throws: an Apple bug in the Simulator crashes Core Animation's overlay renderer.",
                fix: "Export on a device or on macOS. Previews show overlays on the Simulator too."
            ))
        }

        if multiInputCompositor != nil,
           CompositionBuilder.route(for: clips, multiInputCompositor: multiInputCompositor) == .transitions {
            report(Diagnostic(
                kind: .ignoredCompositor, severity: .warning,
                message: "compositor(_:) is set, but every clip plays on one track with transitions, so the engine never runs it.",
                fix: "Put clips on a Track or place one with .at(time:), so the composition takes the multi-track path."
            ))
        }
        let preRendered = Self.preRenderedPaths(in: clips.enumerated().map { ($0.element, [$0.offset]) })

        var sources: [URL: SourceFacts] = [:]
        var reported: Set<ReportKey> = []
        for (clip, path) in Self.mediaClips(in: clips) {
            if let video = clip as? VideoClip {
                let reference = ClipReference(id: video.clipID, path: path)
                let facts: SourceFacts
                if let known = sources[video.url] {
                    facts = known
                } else {
                    facts = await SourceFacts.load(video.url)
                    sources[video.url] = facts
                }
                for diagnostic in sourceDiagnostics(for: video, facts: facts, at: reference)
                where reported.insert(ReportKey(url: video.url, kind: diagnostic.kind)).inserted {
                    report(diagnostic)
                }
                if LayerWork.isNeeded(for: video), preRendered.contains(path) {
                    let what = video.filters.isEmpty ? "compositors" : video.compositors.isEmpty ? "filters" : "filters and compositors"
                    report(Diagnostic(
                        kind: .filterPreRender, severity: .info,
                        message: "This clip's \(what) are rendered in a pass of their own before the export, which costs one extra encode.",
                        clip: reference
                    ))
                }
            }
        }

        return found
            .enumerated()
            .sorted { a, b in
                let (x, y) = (a.element, b.element)
                if x.diagnostic.severity != y.diagnostic.severity { return x.diagnostic.severity > y.diagnostic.severity }
                if x.order != y.order { return x.order.lexicographicallyPrecedes(y.order) }
                return a.offset < b.offset
            }
            .map(\.element.diagnostic)
    }

    private struct ReportKey: Hashable {
        let url: URL
        let kind: Diagnostic.Kind
    }

    /// The paths of the clips whose filters and compositors `FilterProcessor`
    /// pre-renders, following `CompositionBuilder`'s routing. Since 1.5 the compositor
    /// runs them everywhere except in a sequence with transitions: a chain on the
    /// transitions route, and a chain or Track the multi-track builder pre-renders by
    /// building it separately.
    static func preRenderedPaths(in items: [(clip: any Clip, path: [Int])]) -> Set<[Int]> {
        let clips = items.map(\.clip)
        let chained = items.filter { $0.clip.startTime == nil && !($0.clip is Track) }
        func videoPaths(_ items: [(clip: any Clip, path: [Int])]) -> Set<[Int]> {
            Set(items.filter { $0.clip is VideoClip }.map(\.path))
        }
        switch CompositionBuilder.route(for: clips, multiInputCompositor: nil) {
        case .simple:
            return []
        case .transitions:
            return videoPaths(chained)
        case .multiTrack:
            var paths: Set<[Int]> = []
            if chained.contains(where: { $0.clip is Transition }) {
                // Built separately; a chain that would route here again is drawn on the
                // transitions route.
                let inner = chained.count == items.count ? videoPaths(chained) : preRenderedPaths(in: chained)
                paths.formUnion(inner)
            }
            for item in items {
                guard let track = item.clip as? Track,
                      track.clips.contains(where: { $0 is Transition || $0 is Track }) else { continue }
                paths.formUnion(preRenderedPaths(in: track.clips.enumerated().map { ($0.element, item.path + [$0.offset]) }))
            }
            return paths
        }
    }

    /// Every clip that isn't a ``Transition`` or a ``Track``, with its builder path,
    /// in builder order. A Track's clips follow it, however deeply nested.
    static func mediaClips(in clips: [any Clip], under prefix: [Int] = []) -> [(clip: any Clip, path: [Int])] {
        clips.enumerated().flatMap { index, clip -> [(clip: any Clip, path: [Int])] in
            let path = prefix + [index]
            if let track = clip as? Track { return mediaClips(in: track.clips, under: path) }
            if clip is Transition { return [] }
            return [(clip, path)]
        }
    }

    private func sourceDiagnostics(for clip: VideoClip, facts: SourceFacts, at reference: ClipReference) -> [Diagnostic] {
        let name = clip.url.lastPathComponent
        let track: SourceFacts.VideoTrack
        switch facts {
        case .notAFileURL:
            return [Diagnostic(
                kind: .unreadableSource, severity: .error,
                message: "\(clip.url.absoluteString) isn't a file URL, and kadr reads local files.",
                fix: "Download it first and use the file's URL.", clip: reference
            )]
        case .missing:
            return [Diagnostic(
                kind: .unreadableSource, severity: .error,
                message: "There's no file at \(clip.url.path).",
                fix: "Check the URL. SampleMedia.movieFileURL() gives a placeholder movie.", clip: reference
            )]
        case .noVideoTrack:
            return [Diagnostic(
                kind: .unreadableSource, severity: .error,
                message: "\(name) has no video track.",
                fix: "Use a movie file. For sound alone, use an AudioTrack.", clip: reference
            )]
        case .unreadable(let reason):
            return [Diagnostic(
                kind: .unreadableSource, severity: .error,
                message: "\(name) can't be read: \(reason)",
                fix: "Check that the file is a movie AVFoundation can open.", clip: reference
            )]
        case .video(let found):
            track = found
        }

        var diagnostics: [Diagnostic] = []
        let exportRate = Double(preset.frameRate)
        let size = preset.resolution

        // At half speed a 60 fps source shows 30 different frames a second, so it's
        // the rate after speed that has to fit the export.
        let shownRate = track.nominalFrameRate * clip.speedRate
        if shownRate > exportRate * 1.01 {
            let rate = Int(shownRate.rounded(.up))
            let speed = clip.speedRate == 1 ? "" : " at \(Self.number(clip.speedRate))× speed"
            diagnostics.append(Diagnostic(
                kind: .frameRateDowngrade, severity: .warning,
                message: "\(name) is \(Self.number(track.nominalFrameRate)) fps\(speed) and the export is \(preset.frameRate) fps, so frames are dropped and motion is less smooth.",
                fix: "Export at its rate with .preset(.custom(width: \(Int(size.width)), height: \(Int(size.height)), frameRate: \(rate), codec: \(preset.codec == .hevc ? ".hevc" : ".h264"))).",
                clip: reference
            ))
        }

        if let timing = track.timing, timing.isVariable {
            diagnostics.append(Diagnostic(
                kind: .variableFrameRate, severity: .warning,
                message: "\(name) has a variable frame rate (\(Self.number(timing.slowest))–\(Self.number(timing.fastest)) fps). Its frames are resampled to the export's \(preset.frameRate) fps, which can look like stutter.",
                fix: "Nothing is needed for timing or sync. For smoother motion, record at a constant frame rate.",
                clip: reference
            ))
        }

        if let hdr = track.hdr {
            diagnostics.append(Diagnostic(
                kind: .hdrToSDR, severity: .warning,
                message: "\(name) is HDR (\(hdr)), and kadr exports 8-bit SDR, so it's converted to SDR.",
                clip: reference
            ))
        }

        // A clip with a transform is being laid out by hand: its crop is deliberate.
        if clip.transform == nil, clip.transformAnimation == nil,
           track.displaySize.width > 0, track.displaySize.height > 0, size.width > 0, size.height > 0 {
            let source = track.displaySize.width / track.displaySize.height
            let frame = size.width / size.height
            let shown = min(source / frame, frame / source)
            if shown < 1 / 1.1 {
                let percent = Int(((1 - shown) * 100).rounded())
                diagnostics.append(Diagnostic(
                    kind: .aspectFillCrop, severity: .info,
                    message: "\(name) is \(Int(track.displaySize.width))×\(Int(track.displaySize.height)) and the export is \(Int(size.width))×\(Int(size.height)), so filling the frame crops \(percent)% of it.",
                    fix: "Choose a preset of its shape, or show all of it with .transform(Transform(scale: \(Self.number(shown)))).",
                    clip: reference
                ))
            }
        }
        return diagnostics
    }

    /// `30`, `29.97`, `0.5`: at most two decimals, none when whole.
    static func number(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

/// What `diagnose()` reads from a source file: metadata only.
enum SourceFacts: Sendable {
    case notAFileURL
    case missing
    case noVideoTrack
    case unreadable(String)
    case video(VideoTrack)

    struct VideoTrack: Sendable {
        let displaySize: CGSize
        let nominalFrameRate: Double
        let timing: FrameTiming?
        /// `"HLG"`, `"PQ"` or `"HDR"`, or `nil` for SDR.
        let hdr: String?
    }

    struct FrameTiming: Sendable {
        let slowest: Double
        let fastest: Double
        var isVariable: Bool { fastest / slowest > 1.1 }
    }

    static func load(_ url: URL) async -> SourceFacts {
        guard url.isFileURL else { return .notAFileURL }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else {
                return .noVideoTrack
            }
            let (size, transform, rate, descriptions, characteristics) = try await track.load(
                .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions, .mediaCharacteristics
            )
            let shown = CGRect(origin: .zero, size: size).applying(transform).size
            return .video(VideoTrack(
                displaySize: CGSize(width: abs(shown.width), height: abs(shown.height)),
                nominalFrameRate: Double(rate),
                timing: try await frameTiming(of: track),
                hdr: hdr(descriptions.first, characteristics: characteristics)
            ))
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// Every frame's presentation time, read with a sample cursor, which walks the
    /// container's sample table without loading any frame data. The fastest and
    /// slowest rates are the 5th and 95th percentile of the frame intervals, so one
    /// odd frame (a short last frame, an edit) doesn't make a file variable.
    static func frameTiming(of track: AVAssetTrack) async throws -> FrameTiming? {
        guard try await track.load(.canProvideSampleCursors),
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { return nil }
        var times: [Double] = []
        repeat {
            let time = cursor.presentationTimeStamp
            if time.isNumeric { times.append(time.seconds) }
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        return frameTiming(presentationTimes: times)
    }

    /// Timing from presentation times in any order; `nil` below three frames.
    static func frameTiming(presentationTimes: [Double]) -> FrameTiming? {
        let times = presentationTimes.sorted()
        guard times.count >= 3 else { return nil }
        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 > 0 }.sorted()
        guard !intervals.isEmpty else { return nil }
        let shortest = intervals[Int(Double(intervals.count - 1) * 0.05)]
        let longest = intervals[Int(Double(intervals.count - 1) * 0.95)]
        return FrameTiming(slowest: 1 / longest, fastest: 1 / shortest)
    }

    static func hdr(_ description: CMFormatDescription?, characteristics: [AVMediaCharacteristic]) -> String? {
        let transfer = description.flatMap {
            CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        }
        if transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String { return "HLG" }
        if transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String { return "PQ" }
        return characteristics.contains(.containsHDRVideo) ? "HDR" : nil
    }
}
