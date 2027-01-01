import AVFoundation
import CoreMedia
import CoreImage
import Metal

internal enum CompositionBuilder {

    /// How many pre-renders are nested inside the current one. Tracks inside
    /// Tracks nest legitimately, a few levels at most; past `maxPreRenderDepth`
    /// the composition is looping, and export throws instead of hanging. An
    /// unbounded loop here once made a plain Ken Burns slideshow export forever.
    @TaskLocal static var preRenderDepth = 0
    static let maxPreRenderDepth = 32

    struct CompositionResult: @unchecked Sendable {
        let composition: AVMutableComposition
        let audioMix: AVMutableAudioMix?
        let videoComposition: AVMutableVideoComposition?
    }

    /// Whether the video being built is exported with an alpha channel. Set by
    /// `build(transparent:)` for its duration, so the builders and the image encoder
    /// read it without passing it through every call. Added in 1.6.
    @TaskLocal static var transparent = false

    /// Whether `build` takes the multi-track path, the only one that runs a
    /// ``MultiInputCompositor``. `Video.diagnose()` asks the same question.
    static func usesMultiTrackPath(_ clips: [any Clip]) -> Bool {
        clips.contains { $0.startTime != nil || $0 is Track || $0.hasAnimationOrLayout }
    }

    /// Which builder a composition takes.
    enum Route: Equatable {
        /// One track, the built-in compositor.
        case simple
        /// A chain with transitions, on two alternating tracks. With `inCompositor`,
        /// `KadrVideoCompositor` draws every frame, transitions included, and runs the
        /// clips' filters and compositors and the video's ``MultiInputCompositor``.
        case transitions(inCompositor: Bool)
        /// A track per piece, and two for a run with transitions. With `inCompositor`,
        /// `KadrVideoCompositor` draws every frame: it runs the clips' filters and
        /// compositors (no pre-render), draws runs with transitions, and runs the
        /// video's ``MultiInputCompositor``.
        case multiTrack(inCompositor: Bool)
    }

    /// The route `build` takes. `Video.diagnose()` asks the same question.
    ///
    /// Since 1.5 a composition with clip filters or compositors, or with a
    /// ``MultiInputCompositor``, is drawn by `KadrVideoCompositor`: on the multi-track
    /// route, or on the transitions route for a chain with transitions. Filters cost no
    /// pre-render, and the compositor runs whatever the shape of the composition.
    static func route(
        for clips: [any Clip], multiInputCompositor: (any MultiInputCompositor)?, videoEffects: [any VideoEffect] = [],
        hasRenderableOverlays: Bool = false
    ) -> Route {
        // A transparent video is drawn by kadr's compositor, whose frames keep their
        // alpha: the built-in one fills what nothing covers with black.
        let compositorWork = multiInputCompositor != nil || !videoEffects.isEmpty || hasRenderableOverlays
            || hasDirectLayerWork(clips) || hasBlendModes(clips) || hasRegions(clips) || transparent
        if usesMultiTrackPath(clips) { return .multiTrack(inCompositor: compositorWork || hasTransitionGroups(clips)) }
        if clips.contains(where: { $0 is any TransitionClip }) {
            // A custom transition is drawn by the compositor.
            return .transitions(inCompositor: compositorWork || clips.contains { $0 is EffectTransition })
        }
        return compositorWork ? .multiTrack(inCompositor: true) : .simple
    }

    /// Whether, on the multi-track route, the chain or a Track has transitions, so the
    /// compositor draws it as a `TransitionGroup`. A Track that holds Tracks is built
    /// separately instead.
    static func hasTransitionGroups(_ clips: [any Clip]) -> Bool {
        if clips.contains(where: { $0.startTime == nil && $0 is any TransitionClip }) { return true }
        return clips.contains { clip in
            guard let track = clip as? Track else { return false }
            return !track.clips.contains { $0 is Track } && track.clips.contains { $0 is any TransitionClip }
        }
    }

    /// Whether a clip this build inserts itself, rather than inside a piece it
    /// pre-renders by building it separately, has filters or compositors.
    ///
    /// A Track that holds Tracks is built separately; its clips are that build's
    /// business. Every other clip is inserted directly.
    static func hasDirectLayerWork(_ clips: [any Clip]) -> Bool {
        var direct = clips.filter { !($0 is Track) }
        for case let track as Track in clips where !track.clips.contains(where: { $0 is Track }) {
            // A Track drawn directly takes its effects in the compositor.
            if !track.effects.isEmpty { return true }
            direct += track.clips
        }
        return direct.contains(where: LayerWork.isNeeded)
    }

    /// Whether a clip or Track this build draws mixes with the layers below in a
    /// ``BlendMode`` other than normal, which only the compositor can do. A Track
    /// that holds Tracks is built separately, so only its own mode counts here.
    static func hasBlendModes(_ clips: [any Clip]) -> Bool {
        clips.contains { clip in
            if BlendSpan.blends(clip.blendMode) { return true }
            guard let track = clip as? Track, !track.clips.contains(where: { $0 is Track }) else { return false }
            return track.clips.contains { BlendSpan.blends($0.blendMode) }
        }
    }

    /// `clip` with the region and fit of the Track it's in, where it has none of its
    /// own, so a clip that's encoded for its layout (an image) knows it.
    static func inheritingLayout(_ clip: any Clip, from track: Track, region: Bool = true) -> any Clip {
        let inherited = region ? track.region : nil
        switch clip {
        case let image as ImageClip:
            return image.with { $0.region = $0.region ?? inherited; $0.fitBackground = $0.fitBackground ?? track.fitBackground }
        case let video as VideoClip:
            return video.with { $0.region = $0.region ?? inherited; $0.fitBackground = $0.fitBackground ?? track.fitBackground }
        case let inner as Track:
            return inner.with { $0.fitBackground = $0.fitBackground ?? track.fitBackground }
        default:
            return clip
        }
    }

    /// How a piece over `range` is laid out, or `nil` when it simply fills the frame.
    static func layoutSpan(_ region: Region?, fit: FitBackground?, from range: CMTimeRange, preset: Preset) -> LayoutSpan? {
        guard region != nil || fit != nil else { return nil }
        return LayoutSpan(range: range, rect: (region ?? .full).rect(in: preset.resolution), fit: fit)
    }

    /// Whether a clip or Track this build draws is placed in a ``Region``, which the
    /// compositor cuts it to, or fitted, which the compositor draws the background of. A Track that holds Tracks is built separately, so only
    /// its own region counts here.
    static func hasRegions(_ clips: [any Clip]) -> Bool {
        clips.contains { clip in
            if clip.region != nil || clip.fitBackground != nil { return true }
            guard let track = clip as? Track, !track.clips.contains(where: { $0 is Track }) else { return false }
            return track.clips.contains { $0.region != nil || $0.fitBackground != nil }
        }
    }

    static func build(
        from clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect? = nil,
        multiInputCompositor: (any MultiInputCompositor)? = nil,
        compositorWindow: CMTimeRange? = nil,
        videoEffects: [any VideoEffect] = [],
        renderableOverlays: [any OverlayRenderable] = [],
        transparent: Bool = false
    ) async throws -> CompositionResult {
        try await $transparent.withValue(transparent) {
            let result = try await buildComposition(
                from: clips, audioTracks: audioTracks, preset: preset, cropRect: cropRect,
                multiInputCompositor: multiInputCompositor, compositorWindow: compositorWindow,
                videoEffects: videoEffects, renderableOverlays: renderableOverlays
            )
            if transparent {
                for case let instruction as KadrVideoCompositionInstruction in result.videoComposition?.instructions ?? [] {
                    instruction.isTransparent = true
                }
            }
            return result
        }
    }

    private static func buildComposition(
        from clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect?,
        multiInputCompositor: (any MultiInputCompositor)?,
        compositorWindow: CMTimeRange?,
        videoEffects: [any VideoEffect],
        renderableOverlays: [any OverlayRenderable]
    ) async throws -> CompositionResult {
        let clips = try await preparingRenderables(
            in: try await resolvingUntrimmedDurations(in: clips),
            setup: effectSetup(renderSize: cropRect?.size ?? preset.resolution, preset: preset)
        )
        // Multi-track path engages whenever any clip has an explicit startTime or is a Track —
        // both shapes of the v0.6 hybrid DSL produce parallel sub-timelines. v0.8 also routes
        // transform-bearing single-track compositions through this path, since the multi-track
        // builder is the only one that produces a videoComposition with per-clip layer
        // instructions (which is where setTransform(_:at:) lives).
        let files = TemporaryFiles()
        let result = try await TemporaryFiles.$current.withValue(files) {
            try await buildRouted(
                clips: clips, audioTracks: audioTracks, preset: preset, cropRect: cropRect,
                multiInputCompositor: multiInputCompositor, compositorWindow: compositorWindow,
                videoEffects: videoEffects, renderableOverlays: renderableOverlays
            )
        }
        files.attach(to: result.composition)
        removeEmptyAudioTracks(from: result)
        return result
    }

    private static func buildRouted(
        clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect?,
        multiInputCompositor: (any MultiInputCompositor)?,
        compositorWindow: CMTimeRange?,
        videoEffects: [any VideoEffect],
        renderableOverlays: [any OverlayRenderable]
    ) async throws -> CompositionResult {
        let result: CompositionResult
        switch route(
            for: clips, multiInputCompositor: multiInputCompositor, videoEffects: videoEffects,
            hasRenderableOverlays: !renderableOverlays.isEmpty
        ) {
        case .multiTrack(let inCompositor):
            result = try await buildMultiTrack(
                clips: clips,
                audioTracks: audioTracks,
                preset: preset,
                cropRect: cropRect,
                multiInputCompositor: multiInputCompositor,
                compositorWindow: compositorWindow,
                videoEffects: videoEffects,
                renderableOverlays: renderableOverlays,
                runsInCompositor: inCompositor
            )
        case .transitions(let inCompositor):
            result = try await buildWithTransitions(
                clips: clips, audioTracks: audioTracks, preset: preset, cropRect: cropRect,
                multiInputCompositor: multiInputCompositor, compositorWindow: compositorWindow,
                videoEffects: videoEffects, renderableOverlays: renderableOverlays, runsInCompositor: inCompositor
            )
        case .simple:
            result = try await buildSimple(clips: clips, audioTracks: audioTracks, preset: preset, cropRect: cropRect)
        }
        return result
    }

    /// Prepares every ``RenderableClip``, however deep in Tracks, into a
    /// `PreparedRenderable` the builders insert as a placeholder, and fails on a clip
    /// kadr can't render, which before 1.5 was silently left out.
    static func preparingRenderables(in clips: [any Clip], setup: EffectSetup) async throws -> [any Clip] {
        var result: [any Clip] = []
        for clip in clips {
            switch clip {
            case let renderable as any RenderableClip:
                result.append(try await PreparedRenderable(renderable, setup: setup))
            case let track as Track:
                let clips = try await preparingRenderables(in: track.clips, setup: setup)
                result.append(track.with { $0.clips = clips })
            case is VideoClip, is ImageClip, is TitleSequence, is PreparedRenderable, is any TransitionClip:
                result.append(clip)
            default:
                throw KadrError.unsupportedFormat(
                    "\(type(of: clip)) isn't a clip kadr can render. Conform it to RenderableClip to draw its frames."
                )
            }
        }
        return result
    }

    /// Trims each untrimmed `VideoClip` to its whole asset when the clips include a
    /// transition.
    ///
    /// An untrimmed clip reports a duration of zero until its asset loads, and
    /// transition planning needs every clip's length, so a crossfade between two
    /// untrimmed clips used to be rejected with "requires both adjacent clips to have
    /// a known duration". Export, preview and thumbnails all build here, and all of
    /// them are async, so the length is read here instead.
    static func resolvingUntrimmedDurations(in clips: [any Clip]) async throws -> [any Clip] {
        guard clips.contains(where: { $0 is any TransitionClip }) else { return clips }
        var resolved: [any Clip] = []
        resolved.reserveCapacity(clips.count)
        for clip in clips {
            guard let video = clip as? VideoClip, video.trimRange == nil else {
                resolved.append(clip)
                continue
            }
            let duration: CMTime
            do {
                duration = try await AVURLAsset(url: video.url).load(.duration)
            } catch {
                throw KadrError.invalidURL(video.url)
            }
            guard duration.isNumeric, duration > .zero else { throw KadrError.invalidURL(video.url) }
            resolved.append(video.trimmed(to: CMTimeRange(start: .zero, duration: duration)))
        }
        return resolved
    }

    /// Drops composition audio tracks that ended up with no segments, plus any
    /// audio-mix parameters that reference them.
    ///
    /// The build paths create their composition audio tracks up front, before
    /// knowing whether any clip will actually insert audio. When none does
    /// (video-only sources, all clips muted), the empty track makes
    /// `AVAssetExportSession.compatibility(ofExportPreset:with:outputFileType:)`
    /// return `false` for the re-encoding presets — sending the export down the
    /// passthrough fallback, which cannot apply a `videoComposition` and silently
    /// drops transitions, overlays, crop and the preset's resolution/codec.
    /// See https://github.com/SteliyanH/kadr/issues/201
    private static func removeEmptyAudioTracks(from result: CompositionResult) {
        let emptyTracks = result.composition.tracks(withMediaType: .audio).filter { $0.segments.isEmpty }
        guard !emptyTracks.isEmpty else { return }
        let removedIDs = Set(emptyTracks.map(\.trackID))
        for track in emptyTracks {
            result.composition.removeTrack(track)
        }
        if let mix = result.audioMix {
            mix.inputParameters = mix.inputParameters.filter { !removedIDs.contains($0.trackID) }
        }
    }

    // MARK: - Multi-track path (v0.6 Tier 4a)
    //
    // Lays out parallel video tracks for free-floating clips and Track {} blocks
    // alongside the implicit-chain main track. AVFoundation's default compositor handles
    // alpha-composite later-over-earlier — the v0.5 Compositor protocol's multi-input
    // counterpart (Video.multiInputCompositor) is not yet engaged in 4a; that requires
    // a custom AVVideoCompositing implementation and ships in Tier 4b.
    //
    // A chain with transitions, and a Track with transitions, are laid out on two
    // alternating tracks and drawn by the compositor as one layer (`TransitionGroup`,
    // 1.5; until then each was pre-rendered to a temp .mp4). A Track that holds Tracks
    // is still pre-rendered: its contents are a composition of their own.

    private static func buildMultiTrack(
        clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect? = nil,
        multiInputCompositor: (any MultiInputCompositor)? = nil,
        compositorWindow: CMTimeRange? = nil,
        videoEffects: [any VideoEffect] = [],
        renderableOverlays: [any OverlayRenderable] = [],
        runsInCompositor: Bool = false
    ) async throws -> CompositionResult {
        let composition = AVMutableComposition()
        // Effects on Tracks drawn directly, by the composition track their clips are on.
        var trackEffects: [CMPersistentTrackID: GroupEffects] = [:]

        // Filters and compositors of the clips inserted below, run by the compositor
        // instead of being pre-rendered, keyed by the composition track they're on.
        var layerWork: [CMPersistentTrackID: [LayerWork]] = [:]
        func recordWork(
            _ clip: any Clip, on track: AVMutableCompositionTrack, from start: CMTime, to end: CMTime,
            region: Region? = nil, fit: FitBackground? = nil
        ) {
            guard runsInCompositor, LayerWork.isNeeded(for: clip) else { return }
            var work = LayerWork(range: CMTimeRange(start: start, end: end), clip: clip)
            work.lay(out: layoutSpan(region, fit: fit, from: work.range, preset: preset))
            layerWork[track.trackID, default: []].append(work)
        }
        // Blend modes of the pieces inserted below, by the composition track they're
        // drawn under.
        var blendModes: [CMPersistentTrackID: [BlendSpan]] = [:]
        func recordBlend(_ mode: BlendMode?, on track: AVMutableCompositionTrack, from start: CMTime, to end: CMTime) {
            guard runsInCompositor, BlendSpan.blends(mode), let mode else { return }
            blendModes[track.trackID, default: []].append(
                BlendSpan(range: CMTimeRange(start: start, end: end), mode: mode)
            )
        }
        // How the pieces inserted below are laid out, by the composition track they're
        // on: the region they're in, in pixels of the canvas, and whether they're fitted.
        var regions: [CMPersistentTrackID: [LayoutSpan]] = [:]
        func recordLayout(
            _ region: Region?, fit: FitBackground?, on track: AVMutableCompositionTrack, from start: CMTime, to end: CMTime
        ) {
            guard let span = layoutSpan(region, fit: fit, from: CMTimeRange(start: start, end: end), preset: preset) else { return }
            regions[track.trackID, default: []].append(span)
        }
        let compositionAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        // Per-piece video tracks, in declaration order: earlier = lower (background),
        // later = on top. AVFoundation reads layer instructions top-first, so step 3
        // emits them in reverse.
        var videoTracks: [AVMutableCompositionTrack] = []
        var clipAudioRanges: [CMTimeRange] = []
        var clipVolumes: [ClipVolume] = []
        var totalDuration: CMTime = .zero

        // Per-track animation info, indexed parallel to `videoTracks`. Each entry is a
        // list of clip-level animation records (static transform/opacity + their optional
        // keyframe animations + the clip's absolute composition start time and duration).
        // The layer-instruction builder samples animations at preset frame rate within
        // each clip's window. Empty list = pre-v0.8 behavior (base aspect-fill + crop only).
        var trackAnimations: [[ClipAnimationInfo]] = []

        // Runs of clips with transitions, each drawn by the compositor as one layer.
        var groups: [TransitionGroup] = []
        var groupWork: [CMPersistentTrackID: [LayerWork]] = [:]
        var groupAudio: [AVMutableAudioMixInputParameters] = []
        let cropOffset = cropRect?.origin ?? .zero
        func addGroup(_ clips: [any Clip], from start: CMTime, track: Track? = nil) async throws {
            let clips = track.map { track in clips.map { inheritingLayout($0, from: track) } } ?? clips
            let laidOut = try await layOutGroup(
                clips, from: start, in: composition, preset: preset, cropOffset: cropOffset, work: &groupWork,
                trackBlendMode: track?.blendMode, trackRegion: track?.region, trackFit: track?.fitBackground
            )
            regions.merge(laidOut.regions) { $0 + $1 }
            // The compositor draws the group as one layer, under its first track.
            for span in laidOut.blendModes {
                recordBlend(span.mode, on: laidOut.videoTracks[0], from: span.range.start, to: span.range.end)
            }
            var group = laidOut.group
            if let track {
                group.region = track.region?.rect(in: preset.resolution)
                group.opacity = track.opacityFactor
                if !track.effects.isEmpty {
                    group.effects = GroupEffects(range: group.range, effects: track.effects, target: .track(track.clipID))
                }
            }
            groups.append(group)
            videoTracks += laidOut.videoTracks
            trackAnimations += laidOut.animations
            groupAudio += laidOut.audioParameters
            clipAudioRanges += laidOut.clipAudioRanges
            totalDuration = CMTimeMaximum(totalDuration, group.range.end)
        }

        // 1. Implicit-chain clips → main video track at t=0
        let chained = clips.filter { $0.startTime == nil && !($0 is Track) }
        if chained.contains(where: { $0 is any TransitionClip }) {
            try await addGroup(chained, from: .zero)
        } else if !chained.isEmpty {
            guard let mainTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create main video track"]))
            }
            videoTracks.append(mainTrack)
            var insertion: CMTime = .zero
            var chainAnimations: [ClipAnimationInfo] = []

            for clip in chained {
                let beforeIP = insertion
                let contributesAudio = try await insertChainClip(
                    clip,
                    videoTrack: mainTrack,
                    audioTrack: compositionAudioTrack,
                    at: &insertion,
                    preset: preset,
                    volumes: &clipVolumes
                )
                recordWork(clip, on: mainTrack, from: beforeIP, to: insertion, region: clip.region, fit: clip.fitBackground)
                recordBlend(clip.blendMode, on: mainTrack, from: beforeIP, to: insertion)
                recordLayout(clip.region, fit: clip.fitBackground, on: mainTrack, from: beforeIP, to: insertion)
                if contributesAudio {
                    clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertion, beforeIP)))
                }
                if clip.hasAnimationOrLayout {
                    chainAnimations.append(ClipAnimationInfo(
                        clipStart: beforeIP,
                        clipDuration: CMTimeSubtract(insertion, beforeIP),
                        transform: clip.transform,
                        transformAnimation: clip.transformAnimation,
                        opacity: clip.opacity,
                        opacityAnimation: clip.opacityAnimation
                    ))
                }
            }
            trackAnimations.append(chainAnimations)
            totalDuration = CMTimeMaximum(totalDuration, insertion)
        }

        // 2. Free-floating clips and Tracks → each gets its own parallel video track
        for clip in clips where clip.startTime != nil || clip is Track {
            if let track = clip as? Track, !track.clips.contains(where: { $0 is Track }),
               track.clips.contains(where: { $0 is any TransitionClip }) {
                try await addGroup(
                    try await resolvingUntrimmedDurations(in: track.clips), from: track.startTime ?? .zero, track: track
                )
                continue
            }
            guard let parallelTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create parallel video track"]))
            }
            videoTracks.append(parallelTrack)

            // Track {}'s startTime is always non-nil (the type's invariant). Free-floating
            // single clips also have non-nil startTime here (filtered by the where clause).
            var insertion = clip.startTime ?? .zero

            // v0.8.2: per-track animations array. Lifted up here (was below the if/else)
            // so inner-Track-clip animations can append during the pure-media Track
            // fast path. Free-floater single clips append below the if/else block.
            var parallelAnimations: [ClipAnimationInfo] = []

            if let track = clip as? Track {
                if track.clips.contains(where: { $0 is Track }) {
                    // Track contains nested Tracks — recursive composition.
                    // Pre-render the Track's content to a temp .mp4, then insert that file as a single piece on the
                    // parallel track. The pre-render captures both video and audio, so the
                    // insertion preserves clip audio without extra plumbing.
                    // Its effects are drawn in that separate build, as its video's effects.
                    // Its clips are fitted in that build, so they inherit its fit; its
                    // region places the whole piece, here.
                    let preRenderedURL = try await preRenderTrackToTempFile(
                        track.with { $0.clips = $0.clips.map { inheritingLayout($0, from: track, region: false) } },
                        preset: preset
                    )
                    let beforeIP = insertion
                    // Pre-rendered piece: the inner clips' volumes are already baked
                    // into these frames, so this insertion carries no volume record.
                    try await insertVideoClip(
                        VideoClip(url: preRenderedURL),
                        videoTrack: parallelTrack,
                        audioTrack: compositionAudioTrack,
                        at: &insertion,
                        preset: preset
                    )
                    clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertion, beforeIP)))
                    recordBlend(track.blendMode, on: parallelTrack, from: beforeIP, to: insertion)
                    recordLayout(track.region, fit: track.fitBackground, on: parallelTrack, from: beforeIP, to: insertion)
                    // v0.10 — apply track opacity to the entire pre-rendered piece.
                    if track.opacityFactor != 1.0 {
                        parallelAnimations.append(ClipAnimationInfo(
                            clipStart: beforeIP,
                            clipDuration: CMTimeSubtract(insertion, beforeIP),
                            opacityFactor: track.opacityFactor
                        ))
                    }
                } else {
                    // Pure-media Track — the Tier 4a sequential-insert fast path. v0.8.2:
                    // inner-clip transforms / opacity / animations are now collected
                    // alongside the parallel-track's animations array so the layer
                    // instruction gets per-inner-clip setTransform / setOpacity calls.
                    let groupStart = insertion
                    // With effects the Track is faded after them, as a whole.
                    let hasEffects = runsInCompositor && !track.effects.isEmpty
                    let clipFactor = hasEffects ? 1.0 : track.opacityFactor
                    for innerClip in track.clips.map({ inheritingLayout($0, from: track) }) {
                        let beforeIP = insertion
                        let contributesAudio = try await insertChainClip(
                            innerClip,
                            videoTrack: parallelTrack,
                            audioTrack: compositionAudioTrack,
                            at: &insertion,
                            preset: preset,
                            volumes: &clipVolumes
                        )
                        let region = innerClip.region ?? track.region
                        let fit = innerClip.fitBackground ?? track.fitBackground
                        recordWork(innerClip, on: parallelTrack, from: beforeIP, to: insertion, region: region, fit: fit)
                        recordBlend(innerClip.blendMode ?? track.blendMode, on: parallelTrack, from: beforeIP, to: insertion)
                        recordLayout(region, fit: fit, on: parallelTrack, from: beforeIP, to: insertion)
                        if contributesAudio {
                            clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertion, beforeIP)))
                        }
                        // v0.10 — propagate track.opacityFactor to inner-clip records
                        // so makeLayerInstruction can multiply at emit time. Records
                        // emit even for clips without their own transform/opacity when
                        // the track factor isn't 1.0, so the fade applies uniformly.
                        if innerClip.hasAnimationOrLayout || clipFactor != 1.0 || region != nil || fit != nil {
                            parallelAnimations.append(ClipAnimationInfo(
                                clipStart: beforeIP,
                                clipDuration: CMTimeSubtract(insertion, beforeIP),
                                transform: innerClip.transform,
                                transformAnimation: innerClip.transformAnimation,
                                opacity: innerClip.opacity,
                                opacityAnimation: innerClip.opacityAnimation,
                                opacityFactor: clipFactor
                            ))
                        }
                    }
                    if hasEffects {
                        trackEffects[parallelTrack.trackID] = GroupEffects(
                            range: CMTimeRange(start: groupStart, end: insertion),
                            effects: track.effects, target: .track(track.clipID), opacity: track.opacityFactor
                        )
                    }
                }
            } else {
                let beforeIP = insertion
                let contributesAudio = try await insertChainClip(
                    clip,
                    videoTrack: parallelTrack,
                    audioTrack: compositionAudioTrack,
                    at: &insertion,
                    preset: preset,
                    volumes: &clipVolumes
                )
                recordWork(clip, on: parallelTrack, from: beforeIP, to: insertion, region: clip.region, fit: clip.fitBackground)
                recordBlend(clip.blendMode, on: parallelTrack, from: beforeIP, to: insertion)
                recordLayout(clip.region, fit: clip.fitBackground, on: parallelTrack, from: beforeIP, to: insertion)
                if contributesAudio {
                    clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertion, beforeIP)))
                }
            }

            // Per-parallel-track animation info for free-floater clips: applies for the
            // full clip's lifetime in this track at the clip's startTime. Tracks
            // themselves don't carry transform / opacity (they inherit Clip defaults);
            // inner-Track clip animations were appended already in the pure-media Track
            // fast path above. Pre-rendered Tracks lose per-inner-clip animations into
            // the temp .mp4 — they're baked in by the recursive build.
            if clip.hasAnimationOrLayout {
                parallelAnimations.append(ClipAnimationInfo(
                    clipStart: clip.startTime ?? .zero,
                    clipDuration: CMTimeSubtract(insertion, clip.startTime ?? .zero),
                    transform: clip.transform,
                    transformAnimation: clip.transformAnimation,
                    opacity: clip.opacity,
                    opacityAnimation: clip.opacityAnimation
                ))
            }
            trackAnimations.append(parallelAnimations)

            totalDuration = CMTimeMaximum(totalDuration, insertion)
        }

        // 3. Build the videoComposition with layer instructions for every track. One
        // instruction spans 0..totalDuration. AVFoundation treats the *first* layer
        // instruction as the topmost layer, so they're emitted in reverse declaration
        // order: later tracks render over earlier ones (issue #205).
        //
        // A track whose content ends before totalDuration would otherwise keep showing
        // its last frame for the rest of the instruction, so each track is hidden from
        // its content end onward (issue #206).
        //
        // When a user has set a multiInputCompositor on the Video, swap the default
        // AVFoundation compositor for KadrVideoCompositor (which calls into the user
        // compositor per frame). The instruction is upgraded to a KadrVideoCompositionInstruction
        // subclass that carries the compositor reference, so the custom compositor can
        // read it inside startRequest.
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = cropRect?.size ?? preset.resolution
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(preset.frameRate))

        let cropTransform = CGAffineTransform(translationX: -cropOffset.x, y: -cropOffset.y)

        let contentRanges = videoTracks.map(contentRange(of:))
        let groupTrackIDs = Set(groups.flatMap(\.trackIDs))
        let orientations = await OrientationSchedule.load(for: composition)

        let instruction: AVMutableVideoCompositionInstruction
        if multiInputCompositor != nil || runsInCompositor || !groups.isEmpty {
            let kadrInstruction = KadrVideoCompositionInstruction()
            let setup = effectSetup(renderSize: videoComposition.renderSize, preset: preset)
            kadrInstruction.layerWork = try await resolved(
                layerWork, tracks: videoTracks, orientations: orientations, setup: setup
            )
            if !groups.isEmpty {
                // A group's clips draw on the canvas, before the crop; its effects see the
                // video's frame, as the other routes' do.
                let canvasSetup = cropRect == nil ? setup : effectSetup(renderSize: preset.resolution, preset: preset)
                kadrInstruction.layerWork.merge(
                    try await resolved(groupWork, tracks: videoTracks, orientations: orientations, setup: canvasSetup)
                ) { $0 + $1 }
                for var group in groups {
                    try await group.effects?.prepare(in: setup)
                    kadrInstruction.transitionGroups.append(group)
                }
            }
            for (trackID, var effects) in trackEffects {
                try await effects.prepare(in: setup)
                kadrInstruction.trackEffects[trackID] = effects
            }
            kadrInstruction.videoEffects = try await preparedVideoEffects(
                videoEffects, duration: totalDuration, setup: setup
            )
            kadrInstruction.overlays = try await preparedOverlays(renderableOverlays, duration: totalDuration, setup: setup)
            kadrInstruction.multiInputCompositor = multiInputCompositor
            kadrInstruction.compositorWindow = compositorWindow
            kadrInstruction.blendModes = blendModes
            kadrInstruction.layouts = regions
            kadrInstruction.cropOffset = cropOffset
            // Custom compositor needs to know which track IDs to pull source frames from,
            // in declaration order (the MultiInputCompositor contract: later = on top).
            kadrInstruction.setRequiredSourceTrackIDs(videoTracks.map { $0.trackID })
            // It ignores layer instructions, so it gets the content windows directly and
            // drops a track's input outside them.
            kadrInstruction.contentRanges = Dictionary(
                uniqueKeysWithValues: zip(videoTracks.map(\.trackID), contentRanges)
            )
            instruction = kadrInstruction
            videoComposition.customVideoCompositorClass = KadrVideoCompositor.self
        } else {
            instruction = AVMutableVideoCompositionInstruction()
        }
        instruction.timeRange = CMTimeRange(start: .zero, duration: totalDuration)
        instruction.layerInstructions = videoTracks.indices.reversed().map { index in
            let infos = trackAnimations.indices.contains(index) ? trackAnimations[index] : []
            // A group's tracks are placed on the canvas, and the group crops and hides itself.
            if groupTrackIDs.contains(videoTracks[index].trackID) {
                return makeLayerInstruction(
                    for: videoTracks[index], preset: preset, orientations: orientations, clipAnimations: infos,
                    regions: regions[videoTracks[index].trackID] ?? []
                )
            }
            let contentEnd = contentRanges[index].end
            return makeLayerInstruction(
                for: videoTracks[index],
                preset: preset,
                orientations: orientations,
                cropTransform: cropTransform,
                clipAnimations: infos,
                hiddenFrom: CMTimeCompare(contentEnd, totalDuration) < 0 ? contentEnd : nil,
                regions: regions[videoTracks[index].trackID] ?? []
            )
        }
        videoComposition.instructions = [instruction]

        // 4. Audio mix from background music — same pipeline as buildSimple/Transitions.
        var mixParams = try await buildBackgroundAudioMixParameters(
            composition: composition,
            audioTracks: audioTracks,
            totalDuration: totalDuration,
            clipAudioRanges: clipAudioRanges
        )
        mixParams.append(contentsOf: buildClipVolumeParams(clipVolumes))
        mixParams.append(contentsOf: groupAudio)

        var audioMix: AVMutableAudioMix?
        if !mixParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = mixParams
            audioMix = mix
        }

        return CompositionResult(composition: composition, audioMix: audioMix, videoComposition: videoComposition)
    }

    /// A run of clips with transitions on two new tracks of `composition`, and what the
    /// multi-track build needs to know about it.
    private struct LaidOutGroup {
        let group: TransitionGroup
        /// The two video tracks, and each one's clip layouts, in stacking order.
        let videoTracks: [AVMutableCompositionTrack]
        let animations: [[ClipAnimationInfo]]
        /// The clips' audio, crossfaded through the transitions.
        let audioParameters: [AVMutableAudioMixInputParameters]
        let clipAudioRanges: [CMTimeRange]
        /// The clips' blend modes, for the layer the group is drawn as.
        let blendModes: [BlendSpan]
        /// The regions the clips are placed in, by the track each is on.
        let regions: [CMPersistentTrackID: [LayoutSpan]]
    }

    /// Lays `clips`, a run with transitions, out from `start` on two alternating tracks
    /// of their own, as the transitions route does, for the compositor to draw as one
    /// layer. The clips' filters and compositors go in `work`; their transforms and
    /// opacity go in the tracks' layer instructions.
    private static func layOutGroup(
        _ clips: [any Clip],
        from start: CMTime,
        in composition: AVMutableComposition,
        preset: Preset,
        cropOffset: CGPoint,
        work: inout [CMPersistentTrackID: [LayerWork]],
        trackBlendMode: BlendMode? = nil,
        trackRegion: Region? = nil,
        trackFit: FitBackground? = nil
    ) async throws -> LaidOutGroup {
        let plan = try planTransitions(clips: clips)
        guard
            let videoA = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let videoB = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create video tracks"]))
        }
        let videoTracks = [videoA, videoB]
        let audioTracks = [
            composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
            composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
        ]

        var animations: [[ClipAnimationInfo]] = [[], []]
        var pieces: [TransitionGroup.Piece] = []
        var groupWork: [CMPersistentTrackID: [LayerWork]] = [:]
        var blendModes: [BlendSpan] = []
        var regions: [CMPersistentTrackID: [LayoutSpan]] = [:]
        let layout = try await placeAlternating(
            plan, videoTracks: videoTracks, audioTracks: audioTracks, from: start, preset: preset
        ) { clip, track, range in
            pieces.append(TransitionGroup.Piece(trackID: track.trackID, range: range))
            if let mode = clip.blendMode ?? trackBlendMode, BlendSpan.blends(mode) {
                blendModes.append(BlendSpan(range: range, mode: mode))
            }
            let region = clip.region ?? trackRegion
            let fit = clip.fitBackground ?? trackFit
            let layout = layoutSpan(region, fit: fit, from: range, preset: preset)
            if let layout {
                regions[track.trackID, default: []].append(layout)
            }
            if LayerWork.isNeeded(for: clip) {
                var work = LayerWork(range: range, clip: clip)
                work.lay(out: layout)
                groupWork[track.trackID, default: []].append(work)
            }
            if clip.hasAnimationOrLayout || layout != nil {
                animations[track === videoA ? 0 : 1].append(ClipAnimationInfo(
                    clipStart: range.start,
                    clipDuration: range.duration,
                    transform: clip.transform,
                    transformAnimation: clip.transformAnimation,
                    opacity: clip.opacity,
                    opacityAnimation: clip.opacityAnimation
                ))
            }
        }
        work.merge(groupWork) { $0 + $1 }

        var joins: [TransitionGroup.Join] = []
        for (index, placement) in layout.placements.enumerated() {
            guard let transition = placement.transitionAfter, index + 1 < layout.placements.count else { continue }
            let next = layout.placements[index + 1]
            let kind: TransitionGroup.Kind
            if let custom = transition as? EffectTransition {
                kind = .effect(custom.effect)
            } else {
                switch transition as? Transition {
                case .dissolve, nil: kind = .dissolve
                case .fade: kind = .fade
                case .slide(let direction, _):
                    // Across the region the Track is placed in, if it's in one.
                    let size = trackRegion?.rect(in: preset.resolution).size ?? preset.resolution
                    kind = .slide(offset: slideOffset(direction: direction, renderSize: size))
                }
            }
            joins.append(TransitionGroup.Join(
                range: CMTimeRange(
                    start: CMTimeSubtract(placement.timeRange.end, outgoingTail(of: transition)),
                    duration: transition.duration
                ),
                outgoing: videoTracks[placement.trackIndex].trackID,
                incoming: videoTracks[next.trackIndex].trackID,
                kind: kind
            ))
        }

        return LaidOutGroup(
            group: TransitionGroup(
                trackIDs: videoTracks.map(\.trackID), pieces: pieces, joins: joins,
                canvasSize: preset.resolution, cropOffset: cropOffset
            ),
            videoTracks: videoTracks,
            animations: animations,
            audioParameters: buildClipAudioCrossfadeParams(
                placements: layout.placements, audioTracks: audioTracks, clipVolumes: layout.clipVolumes
            ),
            clipAudioRanges: layout.clipAudioRanges,
            blendModes: blendModes,
            regions: regions
        )
    }

    /// Layer work completed with what's known only once every clip is inserted: each
    /// clip's source orientation and the composition's time mapping for it.
    /// and with its effects prepared.
    private static func resolved(
        _ layerWork: [CMPersistentTrackID: [LayerWork]],
        tracks: [AVMutableCompositionTrack],
        orientations: OrientationSchedule,
        setup: EffectSetup
    ) async throws -> [CMPersistentTrackID: [LayerWork]] {
        var result: [CMPersistentTrackID: [LayerWork]] = [:]
        for (trackID, works) in layerWork {
            let segments = tracks.first { $0.trackID == trackID }?.segments ?? []
            var resolved: [LayerWork] = []
            for var work in works {
                work.orientation = orientations.orientation(for: trackID, at: work.range.start)
                work.timeMappings = segments
                    .filter { !$0.isEmpty && !$0.timeMapping.target.intersection(work.range).isEmpty }
                    .map(\.timeMapping)
                try await work.prepare(in: setup)
                resolved.append(work)
            }
            result[trackID] = resolved
        }
        return result
    }

    /// The whole video's effects, prepared, or `nil` without any.
    private static func preparedVideoEffects(
        _ effects: [any VideoEffect], duration: CMTime, setup: EffectSetup
    ) async throws -> GroupEffects? {
        guard !effects.isEmpty else { return nil }
        var group = GroupEffects(range: CMTimeRange(start: .zero, duration: duration), effects: effects, target: .video)
        try await group.prepare(in: setup)
        return group
    }

    /// Renderable overlays, prepared.
    private static func preparedOverlays(
        _ overlays: [any OverlayRenderable], duration: CMTime, setup: EffectSetup
    ) async throws -> [PreparedOverlay] {
        var prepared: [PreparedOverlay] = []
        for overlay in overlays {
            prepared.append(try await PreparedOverlay(overlay, duration: duration, setup: setup))
        }
        return prepared
    }

    /// What effects are prepared with: one per build, so per export, preview or
    /// thumbnail request.
    private static func effectSetup(renderSize: CGSize, preset: Preset) -> EffectSetup {
        EffectSetup(
            renderSize: renderSize,
            frameRate: preset.frameRate,
            ciContext: CIContext(options: [.workingColorSpace: NSNull()]),
            device: MTLCreateSystemDefaultDevice()
        )
    }

    /// Pre-render the inner content of a Track that holds Tracks (and maybe transitions)
    /// to a temporary `.mp4` file. The Track is recursively built via the same
    /// `CompositionBuilder.build` dispatch — a Track's clips form a self-contained
    /// sub-timeline, so `buildSimple` / `buildWithTransitions` / `buildMultiTrack`
    /// handle whatever the inner content needs.
    ///
    /// The returned URL is later loaded as a single ``VideoClip`` on the parent's
    /// parallel video track. Temp files are left in `FileManager.temporaryDirectory` for the system
    /// to reap — same convention as the rest of the engine.
    private static func preRenderTrackToTempFile(
        _ track: Track,
        preset: Preset
    ) async throws -> URL {
        try await preRenderClipsToTempFile(clips: track.clips, preset: preset, effects: track.effects)
    }

    /// Renders a sub-timeline to a temp `.mp4` and returns its URL. Since 1.5 only a
    /// Track that holds Tracks is pre-rendered; runs with transitions are drawn by the
    /// compositor (`TransitionGroup`).
    ///
    /// Like the Track variant, the sub-timeline doesn't carry background audio, a crop,
    /// or a multi-input compositor — those are the parent `Video`'s concerns. Pass
    /// empty / nil for those.
    private static func preRenderClipsToTempFile(
        clips: [any Clip],
        preset: Preset,
        effects: [any VideoEffect] = []
    ) async throws -> URL {
        guard preRenderDepth < maxPreRenderDepth else {
            throw KadrError.exportFailed(underlying: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Composition nests more than \(maxPreRenderDepth) pre-renders deep; this is a kadr bug, please report it"]
            ))
        }
        return try await $preRenderDepth.withValue(preRenderDepth + 1) {
            try await preRenderClipsOnce(clips: clips, preset: preset, effects: effects)
        }
    }

    private static func preRenderClipsOnce(
        clips: [any Clip],
        preset: Preset,
        effects: [any VideoEffect] = []
    ) async throws -> URL {
        // A Track's effects are this sub-timeline's video effects.
        let trackResult = try await build(
            from: clips,
            audioTracks: [],
            preset: preset,
            cropRect: nil,
            multiInputCompositor: nil,
            videoEffects: effects
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mp4")
        try? FileManager.default.removeItem(at: outputURL)

        // Choose a compatible preset. HighestQuality is the right call for re-encoded
        // multi-track compositions, but it can be incompatible with some
        // AVMutableComposition shapes — falling back to Passthrough avoids the -11838
        // "Operation not supported" failure. Passthrough can't apply a videoComposition,
        // so when there is one the fallback would silently lose the transitions or
        // tracks this pre-render exists for; throw instead. Same rule as
        // `ExportEngine.export`.
        let preferred = AVAssetExportPresetHighestQuality
        let compatible = await AVAssetExportSession.compatibility(
            ofExportPreset: preferred,
            with: trackResult.composition,
            outputFileType: .mp4
        )
        if !compatible, let lost = ExportEngine.passthroughLoss(
            hasVideoComposition: trackResult.videoComposition != nil
        ) {
            throw ExportEngine.incompatiblePresetError(presetName: preferred, lost: lost)
        }
        let presetName = compatible ? preferred : AVAssetExportPresetPassthrough

        guard let session = AVAssetExportSession(
            asset: trackResult.composition,
            presetName: presetName
        ) else {
            throw KadrError.exportFailed(underlying: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create sub-composition pre-render export session"]
            ))
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.audioMix = trackResult.audioMix
        // Only attach videoComposition when the preset re-encodes; passthrough rejects it.
        if compatible {
            session.videoComposition = trackResult.videoComposition
        }

        await session.export()

        if session.status == .completed {
            return outputURL
        }
        throw KadrError.exportFailed(underlying: session.error ?? NSError(
            domain: "Kadr", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Sub-composition pre-render failed: \(session.status.rawValue)"]
        ))
    }

    /// Insert a single non-transition clip on the given video / audio tracks. Wraps
    /// the per-type ``insertVideoClip`` / ``insertImageClip`` / TitleSequence rendering
    /// in a single uniform call. Returns whether the clip contributes any clip audio.
    private static func insertChainClip(
        _ clip: any Clip,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        at insertionPoint: inout CMTime,
        preset: Preset,
        volumes: inout [ClipVolume]
    ) async throws -> Bool {
        if let videoClip = clip as? VideoClip {
            let placed = try await insertVideoClip(videoClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
            if let placed { volumes.append(placed) }
            return !videoClip.isMuted || videoClip.replacementAudioURL != nil
        }
        if let imageClip = clip as? ImageClip {
            try await insertImageClip(imageClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
            return imageClip.audioURL != nil
        }
        if let title = clip as? TitleSequence {
            let titleImage = title.render(at: preset.resolution)
            let imageClip = ImageClip(titleImage, duration: title.duration)
            try await insertImageClip(imageClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
            return false
        }
        if let renderable = clip as? PreparedRenderable {
            try await insertRenderable(renderable, videoTrack: videoTrack, at: &insertionPoint)
            return false
        }
        // `preparingRenderables` already rejected any other kind.
        return false
    }

    /// Inserts a renderable clip as its placeholder, stretched to the clip's duration.
    /// The compositor draws the clip's frames over it (`LayerWork`).
    private static func insertRenderable(
        _ clip: PreparedRenderable,
        videoTrack: AVMutableCompositionTrack,
        at insertionPoint: inout CMTime
    ) async throws {
        let asset = AVURLAsset(url: try await RenderablePlaceholder.url(for: clip.size))
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Could not read the placeholder for a renderable clip.",
            ]))
        }
        let length = try await asset.load(.duration)
        try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: insertionPoint)
        videoTrack.scaleTimeRange(CMTimeRange(start: insertionPoint, duration: length), toDuration: clip.duration)
        insertionPoint = CMTimeAdd(insertionPoint, clip.duration)
    }

    // MARK: - No-transition path (single video track)

    private static func buildSimple(
        clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect? = nil
    ) async throws -> CompositionResult {
        let composition = AVMutableComposition()
        var insertionPoint: CMTime = .zero

        guard let compositionVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create video track"]))
        }

        let compositionAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var clipAudioRanges: [CMTimeRange] = []
        var clipVolumes: [ClipVolume] = []

        for clip in clips {
            let beforeIP = insertionPoint
            if let videoClip = clip as? VideoClip {
                let placed = try await insertVideoClip(
                    videoClip,
                    videoTrack: compositionVideoTrack,
                    audioTrack: compositionAudioTrack,
                    at: &insertionPoint,
                    preset: preset
                )
                if let placed { clipVolumes.append(placed) }
                if !videoClip.isMuted || videoClip.replacementAudioURL != nil {
                    clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertionPoint, beforeIP)))
                }
            } else if let imageClip = clip as? ImageClip {
                try await insertImageClip(
                    imageClip,
                    videoTrack: compositionVideoTrack,
                    audioTrack: compositionAudioTrack,
                    at: &insertionPoint,
                    preset: preset
                )
                if imageClip.audioURL != nil {
                    clipAudioRanges.append(CMTimeRange(start: beforeIP, duration: CMTimeSubtract(insertionPoint, beforeIP)))
                }
            } else if let title = clip as? TitleSequence {
                // Render the title to a PlatformImage at the export's render size, then
                // dispatch via the existing ImageClip insertion path.
                let titleImage = title.render(at: preset.resolution)
                let imageClip = ImageClip(titleImage, duration: title.duration)
                try await insertImageClip(
                    imageClip,
                    videoTrack: compositionVideoTrack,
                    audioTrack: compositionAudioTrack,
                    at: &insertionPoint,
                    preset: preset
                )
            }
        }

        var mixParams = try await buildBackgroundAudioMixParameters(
            composition: composition,
            audioTracks: audioTracks,
            totalDuration: insertionPoint,
            clipAudioRanges: clipAudioRanges
        )
        mixParams.append(contentsOf: buildClipVolumeParams(clipVolumes))

        var audioMix: AVMutableAudioMix?
        if !mixParams.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = mixParams
            audioMix = mix
        }

        // Upright sources keep the nil videoComposition this path has always returned
        // (consumers build the simple one themselves). A rotated source needs one, since
        // the composition track carries no `preferredTransform` of its own — and so an
        // export that can't apply it now refuses instead of writing a sideways copy.
        let orientations = await OrientationSchedule.load(for: composition)
        let videoComposition = orientations.isAllUpright
            ? nil
            : PlaybackComposer.buildSimpleVideoComposition(
                for: composition, preset: preset, cropRect: cropRect, orientations: orientations
            )

        return CompositionResult(composition: composition, audioMix: audioMix, videoComposition: videoComposition)
    }

    // MARK: - Transition path (alternating tracks + custom videoComposition)

    private static func buildWithTransitions(
        clips: [any Clip],
        audioTracks: [AudioTrack],
        preset: Preset,
        cropRect: CGRect? = nil,
        multiInputCompositor: (any MultiInputCompositor)? = nil,
        compositorWindow: CMTimeRange? = nil,
        videoEffects: [any VideoEffect] = [],
        renderableOverlays: [any OverlayRenderable] = [],
        runsInCompositor: Bool = false
    ) async throws -> CompositionResult {
        var layerWork: [CMPersistentTrackID: [LayerWork]] = [:]
        // 1. Plan: walk clips, validate, produce media items + transition-after links
        let plan = try planTransitions(clips: clips)

        // 2. Build composition with two alternating video + audio tracks
        let composition = AVMutableComposition()

        guard
            let videoTrackA = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
            let videoTrackB = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
            throw KadrError.exportFailed(underlying: NSError(domain: "Kadr", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create video tracks"]))
        }
        let audioTrackA = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        let audioTrackB = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)

        let videoTracks = [videoTrackA, videoTrackB]
        let audioTracksAB = [audioTrackA, audioTrackB]

        // 3. Place each media item; track its actual time range on its assigned track
        let laidOut = try await placeAlternating(
            plan, videoTracks: videoTracks, audioTracks: audioTracksAB, from: .zero, preset: preset
        ) { clip, track, range in
            if runsInCompositor, LayerWork.isNeeded(for: clip) {
                layerWork[track.trackID, default: []].append(LayerWork(range: range, clip: clip))
            }
        }
        let placements = laidOut.placements
        let clipAudioRanges = laidOut.clipAudioRanges
        let clipVolumes = laidOut.clipVolumes

        let totalDuration = placements.last.map { $0.timeRange.end } ?? .zero

        // 4. Build the videoComposition with per-segment instructions
        let orientations = await OrientationSchedule.load(for: composition)
        var customTransitions: [CustomTransitionWork] = []
        let videoComposition = buildVideoComposition(
            placements: placements,
            videoTracks: videoTracks,
            preset: preset,
            orientations: orientations,
            totalDuration: totalDuration,
            cropRect: cropRect,
            customTransitions: &customTransitions
        )
        if runsInCompositor {
            let setup = effectSetup(renderSize: videoComposition.renderSize, preset: preset)
            drawInCompositor(
                videoComposition,
                multiInputCompositor: multiInputCompositor,
                compositorWindow: compositorWindow,
                layerWork: try await resolved(layerWork, tracks: videoTracks, orientations: orientations, setup: setup),
                videoEffects: try await preparedVideoEffects(videoEffects, duration: totalDuration, setup: setup),
                overlays: try await preparedOverlays(renderableOverlays, duration: totalDuration, setup: setup),
                customTransitions: customTransitions
            )
        }

        // 5. Audio crossfade ramps for clip audio on alternating tracks
        var audioMixParameters = buildClipAudioCrossfadeParams(
            placements: placements,
            audioTracks: audioTracksAB,
            clipVolumes: clipVolumes
        )

        // 6. Background audio tracks (same as simple path)
        let bgParams = try await buildBackgroundAudioMixParameters(
            composition: composition,
            audioTracks: audioTracks,
            totalDuration: totalDuration,
            clipAudioRanges: clipAudioRanges
        )
        audioMixParameters.append(contentsOf: bgParams)

        var audioMix: AVMutableAudioMix?
        if !audioMixParameters.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioMixParameters
            audioMix = mix
        }

        return CompositionResult(composition: composition, audioMix: audioMix, videoComposition: videoComposition)
    }

    /// Clips laid out on two alternating tracks, overlapping by their transitions.
    private struct AlternatingLayout {
        var placements: [Placement] = []
        var clipAudioRanges: [CMTimeRange] = []
        var clipVolumes: [ClipVolume] = []
    }

    /// Inserts `plan`'s clips from `start`, alternating between the two tracks, each
    /// pulled back over the one before by its transition. `placed` hears of each clip,
    /// the track it went on and the time it plays.
    private static func placeAlternating(
        _ plan: Plan,
        videoTracks: [AVMutableCompositionTrack],
        audioTracks: [AVMutableCompositionTrack?],
        from start: CMTime,
        preset: Preset,
        placed: (any Clip, AVMutableCompositionTrack, CMTimeRange) -> Void
    ) async throws -> AlternatingLayout {
        var layout = AlternatingLayout()
        var cursor = start
        for (index, item) in plan.items.enumerated() {
            let trackIndex = index % 2
            let videoTrack = videoTracks[trackIndex]
            let audioTrack = audioTracks[trackIndex]

            let startTime = cursor
            var insertionPoint = startTime
            var contributesAudio = false
            if let videoClip = item.clip as? VideoClip {
                let volume = try await insertVideoClip(videoClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
                if let volume { layout.clipVolumes.append(volume) }
                contributesAudio = !videoClip.isMuted || videoClip.replacementAudioURL != nil
            } else if let imageClip = item.clip as? ImageClip {
                try await insertImageClip(imageClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
                contributesAudio = imageClip.audioURL != nil
            } else if let title = item.clip as? TitleSequence {
                let titleImage = title.render(at: preset.resolution)
                let imageClip = ImageClip(titleImage, duration: title.duration)
                try await insertImageClip(imageClip, videoTrack: videoTrack, audioTrack: audioTrack, at: &insertionPoint, preset: preset)
            } else if let renderable = item.clip as? PreparedRenderable {
                try await insertRenderable(renderable, videoTrack: videoTrack, at: &insertionPoint)
            }
            let timeRange = CMTimeRange(start: startTime, end: insertionPoint)
            placed(item.clip, videoTrack, timeRange)
            layout.placements.append(Placement(trackIndex: trackIndex, timeRange: timeRange, transitionAfter: item.transitionAfter))
            if contributesAudio {
                layout.clipAudioRanges.append(timeRange)
            }

            // Advance the cursor: a dissolve overlaps the next clip; a fade does not.
            cursor = timeRange.end
            if let outgoing = item.transitionAfter {
                cursor = CMTimeSubtract(cursor, overlap(during: outgoing))
            }
        }
        return layout
    }

    // MARK: - Per-transition geometry
    //
    // Each transition contributes three quantities:
    //   - overlap:       how much the next clip is pulled back to overlap with this one
    //   - outgoingTail:  how long the outgoing-side effect lasts (within this clip)
    //   - incomingHead:  how long the incoming-side effect lasts (within the next clip)
    //
    // dissolve: clips overlap by `duration`; outgoingTail == incomingHead == overlap == duration
    // fade:     no overlap; each side gets duration/2 within its own clip; tail/head don't share time

    private static func overlap(during transition: any TransitionClip) -> CMTime {
        transition.timelineOverlap
    }

    private static func outgoingTail(of transition: any TransitionClip) -> CMTime {
        transition.sideLength
    }

    private static func incomingHead(of transition: any TransitionClip) -> CMTime {
        transition.sideLength
    }

    // MARK: - Transition planning

    private struct PlannedItem {
        let clip: any Clip
        let transitionAfter: (any TransitionClip)?
    }

    private struct Plan {
        let items: [PlannedItem]
    }

    private struct Placement {
        let trackIndex: Int
        let timeRange: CMTimeRange
        let transitionAfter: (any TransitionClip)?
    }

    private static func planTransitions(clips: [any Clip]) throws -> Plan {
        // Validate: cannot start or end with a transition; cannot have two adjacent transitions
        if clips.first is any TransitionClip {
            throw KadrError.invalidTransition("Composition cannot begin with a transition")
        }
        if clips.last is any TransitionClip {
            throw KadrError.invalidTransition("Composition cannot end with a transition")
        }

        var items: [PlannedItem] = []
        var i = 0
        while i < clips.count {
            let current = clips[i]
            if current is any TransitionClip {
                throw KadrError.invalidTransition("Two transitions cannot be adjacent")
            }

            let next = i + 1 < clips.count ? clips[i + 1] : nil
            if let transition = next as? any TransitionClip {
                // All three transition kinds are now implemented.

                guard let following = i + 2 < clips.count ? clips[i + 2] : nil, !(following is any TransitionClip) else {
                    throw KadrError.invalidTransition("Transition must sit between two media clips")
                }
                if CMTimeCompare(transition.duration, .zero) <= 0 {
                    throw KadrError.invalidTransition("Transition duration must be positive")
                }
                // VideoClip without a trim has duration .zero synchronously (the asset isn't
                // loaded yet) — give a specific error explaining the fix.
                if CMTimeCompare(current.duration, .zero) <= 0 || CMTimeCompare(following.duration, .zero) <= 0 {
                    throw KadrError.invalidTransition(
                        "Transition placement requires both adjacent clips to have a known duration. " +
                        "VideoClip without a trim reports duration .zero synchronously — call .trimmed(to:) to set one."
                    )
                }

                // Each side of the transition must fit within its adjacent clip:
                // - dissolve: full duration overlaps both clips (constraint = duration)
                // - fade: each half (duration/2) sits within its clip's tail/head (constraint = duration/2)
                let perSide = outgoingTail(of: transition)
                if CMTimeCompare(perSide, current.duration) > 0 || CMTimeCompare(perSide, following.duration) > 0 {
                    let tSec = CMTimeGetSeconds(transition.duration)
                    throw KadrError.invalidTransition("Transition (\(tSec)s) does not fit within adjacent clip durations")
                }

                items.append(PlannedItem(clip: current, transitionAfter: transition))
                i += 2
            } else {
                items.append(PlannedItem(clip: current, transitionAfter: nil))
                i += 1
            }
        }
        return Plan(items: items)
    }

    // MARK: - VideoComposition builder for the transition path

    /// Hands a transitions-route composition to `KadrVideoCompositor`. Each built-in
    /// instruction becomes a `KadrVideoCompositionInstruction` with the same layer
    /// instructions, whose opacity, transform and crop the compositor reads back
    /// through `LayerGeometry`, so a dissolve, fade or slide is drawn as before, and the
    /// clips' filters and compositors and the video's compositor run per frame.
    private static func drawInCompositor(
        _ videoComposition: AVMutableVideoComposition,
        multiInputCompositor: (any MultiInputCompositor)?,
        compositorWindow: CMTimeRange?,
        layerWork: [CMPersistentTrackID: [LayerWork]],
        videoEffects: GroupEffects?,
        overlays: [PreparedOverlay],
        customTransitions: [CustomTransitionWork]
    ) {
        videoComposition.instructions = videoComposition.instructions.map { plain in
            let instruction = KadrVideoCompositionInstruction()
            instruction.timeRange = plain.timeRange
            instruction.layerInstructions = (plain as? AVVideoCompositionInstruction)?.layerInstructions ?? []
            instruction.multiInputCompositor = multiInputCompositor
            instruction.compositorWindow = compositorWindow
            instruction.layerWork = layerWork
            instruction.videoEffects = videoEffects
            instruction.overlays = overlays
            instruction.customTransition = customTransitions.first { $0.range == plain.timeRange }
            // Layer instructions list the top layer first; the compositor takes its
            // inputs bottom first.
            instruction.setRequiredSourceTrackIDs(instruction.layerInstructions.reversed().map(\.trackID))
            return instruction
        }
        videoComposition.customVideoCompositorClass = KadrVideoCompositor.self
    }

    private static func buildVideoComposition(
        placements: [Placement],
        videoTracks: [AVMutableCompositionTrack],
        preset: Preset,
        orientations: OrientationSchedule,
        totalDuration: CMTime,
        cropRect: CGRect? = nil,
        customTransitions: inout [CustomTransitionWork]
    ) -> AVMutableVideoComposition {
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = cropRect?.size ?? preset.resolution
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(preset.frameRate))
        let cropOffset = cropRect?.origin ?? .zero
        let cropTransform = CGAffineTransform(translationX: -cropOffset.x, y: -cropOffset.y)

        var instructions: [AVMutableVideoCompositionInstruction] = []

        for (idx, placement) in placements.enumerated() {
            let track = videoTracks[placement.trackIndex]
            let nextPlacement = idx + 1 < placements.count ? placements[idx + 1] : nil

            // Solo segment: from clip start (+incoming head) to clip end (-outgoing tail)
            let incomingHeadDur: CMTime = {
                guard idx > 0, let incoming = placements[idx - 1].transitionAfter else { return .zero }
                return incomingHead(of: incoming)
            }()
            let outgoingTailDur: CMTime = {
                guard let outgoing = placement.transitionAfter else { return .zero }
                return outgoingTail(of: outgoing)
            }()

            let soloStart = CMTimeAdd(placement.timeRange.start, incomingHeadDur)
            let soloEnd = CMTimeSubtract(placement.timeRange.end, outgoingTailDur)

            if CMTimeCompare(soloEnd, soloStart) > 0 {
                let inst = AVMutableVideoCompositionInstruction()
                inst.timeRange = CMTimeRange(start: soloStart, duration: CMTimeSubtract(soloEnd, soloStart))
                inst.layerInstructions = [makeLayerInstruction(for: track, preset: preset, orientations: orientations, cropTransform: cropTransform)]
                instructions.append(inst)
            }

            // Outgoing transition segment(s)
            if let outgoing = placement.transitionAfter, let next = nextPlacement {
                let incomingTrack = videoTracks[next.trackIndex]

                if let custom = outgoing as? EffectTransition {
                    // One overlapping segment, both layers as they are; the compositor
                    // draws the two through the effect.
                    let xRange = CMTimeRange(start: soloEnd, duration: custom.duration)
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = xRange
                    inst.layerInstructions = [
                        makeLayerInstruction(for: track, preset: preset, orientations: orientations, cropTransform: cropTransform),
                        makeLayerInstruction(for: incomingTrack, preset: preset, orientations: orientations, cropTransform: cropTransform),
                    ]
                    instructions.append(inst)
                    customTransitions.append(CustomTransitionWork(
                        range: xRange, outgoing: track.trackID, incoming: incomingTrack.trackID, effect: custom.effect
                    ))
                } else if let builtIn = outgoing as? Transition {
                switch builtIn {
                case .dissolve:
                    // Single overlapping cross-fade segment
                    let xRange = CMTimeRange(start: soloEnd, duration: outgoing.duration)
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = xRange
                    let outLayer = makeLayerInstruction(for: track, preset: preset, orientations: orientations, cropTransform: cropTransform)
                    outLayer.setOpacityRamp(fromStartOpacity: 1.0, toEndOpacity: 0.0, timeRange: xRange)
                    // The incoming clip stays opaque under the outgoing one as it fades.
                    // Before 1.6 both ramped, and the frame dipped to three quarters of
                    // its brightness halfway through.
                    let inLayer = makeLayerInstruction(for: incomingTrack, preset: preset, orientations: orientations, cropTransform: cropTransform)
                    inst.layerInstructions = [outLayer, inLayer]
                    instructions.append(inst)

                case .fade:
                    // Two non-overlapping segments through black: tail-out, then head-in
                    let halfDur = outgoingTailDur
                    let outRange = CMTimeRange(start: soloEnd, duration: halfDur)
                    let outInst = AVMutableVideoCompositionInstruction()
                    outInst.timeRange = outRange
                    let outLayer = makeLayerInstruction(for: track, preset: preset, orientations: orientations, cropTransform: cropTransform)
                    outLayer.setOpacityRamp(fromStartOpacity: 1.0, toEndOpacity: 0.0, timeRange: outRange)
                    outInst.layerInstructions = [outLayer]
                    instructions.append(outInst)

                    let inStart = outRange.end  // = next clip's start (no overlap for fade)
                    let inRange = CMTimeRange(start: inStart, duration: halfDur)
                    let inInst = AVMutableVideoCompositionInstruction()
                    inInst.timeRange = inRange
                    let inLayer = makeLayerInstruction(for: incomingTrack, preset: preset, orientations: orientations, cropTransform: cropTransform)
                    inLayer.setOpacityRamp(fromStartOpacity: 0.0, toEndOpacity: 1.0, timeRange: inRange)
                    inInst.layerInstructions = [inLayer]
                    instructions.append(inInst)

                case .slide(let direction, _):
                    // Single overlapping segment with translation ramps on both layers
                    let xRange = CMTimeRange(start: soloEnd, duration: outgoing.duration)
                    let inst = AVMutableVideoCompositionInstruction()
                    inst.timeRange = xRange

                    let offset = slideOffset(direction: direction, renderSize: preset.resolution)

                    // Each clip moves as the frame showed it: what filling the frame cut
                    // off stays off, or it would come into view over the other clip.
                    func showing(_ base: CGAffineTransform) -> CGRect {
                        CGRect(origin: .zero, size: preset.resolution).applying(base.inverted())
                    }

                    let outBase = baseTransform(for: track, at: placement.timeRange.start, in: preset.resolution, orientations: orientations) ?? .identity
                    let outEnd = outBase.concatenating(CGAffineTransform(translationX: offset.x, y: offset.y))
                    let outLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                    outLayer.setTransformRamp(
                        fromStart: outBase.concatenating(cropTransform),
                        toEnd:     outEnd.concatenating(cropTransform),
                        timeRange: xRange
                    )
                    outLayer.setCropRectangle(showing(outBase), at: xRange.start)

                    let inBase = baseTransform(for: incomingTrack, at: next.timeRange.start, in: preset.resolution, orientations: orientations) ?? .identity
                    let inStart = inBase.concatenating(CGAffineTransform(translationX: -offset.x, y: -offset.y))
                    let inLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: incomingTrack)
                    inLayer.setTransformRamp(
                        fromStart: inStart.concatenating(cropTransform),
                        toEnd:     inBase.concatenating(cropTransform),
                        timeRange: xRange
                    )
                    inLayer.setCropRectangle(showing(inBase), at: xRange.start)

                    inst.layerInstructions = [outLayer, inLayer]
                    instructions.append(inst)
                }
                }
            }
        }

        videoComposition.instructions = instructions
        return videoComposition
    }

    private static func makeLayerInstruction(
        for track: AVMutableCompositionTrack,
        preset: Preset,
        orientations: OrientationSchedule,
        cropTransform: CGAffineTransform = .identity,
        clipAnimations: [ClipAnimationInfo] = [],
        hiddenFrom: CMTime? = nil,
        regions: [LayoutSpan] = []
    ) -> AVMutableVideoCompositionLayerInstruction {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        var transforms = LayerTransformTimeline()

        // The frame a piece fills, or is fitted into: the whole canvas, or its clip's
        // region. A piece in a region is laid out in the region's size and then moves
        // to where it sits.
        func frame(at time: CMTime) -> CGRect {
            regions.first { $0.range.containsTime(time) }?.rect ?? CGRect(origin: .zero, size: preset.resolution)
        }
        func fits(at time: CMTime) -> Bool {
            regions.first { $0.range.containsTime(time) }?.fit != nil
        }
        func placement(at time: CMTime) -> CGAffineTransform {
            let origin = frame(at: time).origin
            return CGAffineTransform(translationX: origin.x, y: origin.y).concatenating(cropTransform)
        }

        // Base layout of each piece of media: upright, scaled to fill, centered, then
        // cropped. Pieces on one track can come from sources with different orientations,
        // so the base is set again where each one starts — except inside a clip that
        // carries its own transform, whose keyframes already include the base.
        let entries = orientations.entries(for: track.trackID)
        if entries.isEmpty && regions.isEmpty {
            if let base = baseTransform(for: track, at: .zero, in: preset.resolution, orientations: orientations) {
                transforms.set(base.concatenating(cropTransform), at: .zero)
            } else if cropTransform != .identity {
                transforms.set(cropTransform, at: .zero)
            }
        } else {
            // Where a piece starts, and where a region starts or ends.
            var times = entries.enumerated().map { index, entry in index == 0 ? CMTime.zero : entry.range.start }
            times += regions.flatMap { [$0.range.start, $0.range.end] }
            if times.isEmpty || times.allSatisfy({ CMTimeCompare($0, .zero) > 0 }) { times.append(.zero) }
            let ordered = times.sorted { CMTimeCompare($0, $1) < 0 }
            var previous: CMTime?
            for time in ordered {
                if let previous, CMTimeCompare(previous, time) == 0 { continue }
                previous = time
                let insideAnimatedClip = clipAnimations.contains { info in
                    CMTimeCompare(info.clipStart, time) < 0
                        && CMTimeCompare(time, CMTimeAdd(info.clipStart, info.clipDuration)) < 0
                }
                if insideAnimatedClip { continue }
                let size = frame(at: time).size
                let base = baseTransform(for: track, at: time, in: size, fit: fits(at: time), orientations: orientations) ?? .identity
                transforms.set(base.concatenating(placement(at: time)), at: time)
            }
        }

        if !clipAnimations.isEmpty {
            applyClipAnimations(
                clipAnimations, to: layer, transforms: &transforms,
                base: { time in
                    baseTransform(for: track, at: time, in: frame(at: time).size, fit: fits(at: time), orientations: orientations)
                },
                frame: frame, placement: placement,
                preset: preset, hiddenFrom: hiddenFrom
            )
        }
        transforms.apply(to: layer)

        // Past its content end AVFoundation would hold the track's last frame for the
        // rest of the instruction; hide it instead (issue #206). Emitted last, and the
        // opacity samples above stop short of this time, so nothing overrides it.
        if let hiddenFrom {
            layer.setOpacity(0, at: hiddenFrom)
        }
        return layer
    }

    /// Emits the per-clip setTransform / setOpacity calls for `makeLayerInstruction`.
    /// Opacity samples at or after `hiddenFrom` are skipped so the track's hide wins.
    private static func applyClipAnimations(
        _ clipAnimations: [ClipAnimationInfo],
        to layer: AVMutableVideoCompositionLayerInstruction,
        transforms: inout LayerTransformTimeline,
        base: (CMTime) -> CGAffineTransform?,
        frame: (CMTime) -> CGRect,
        placement: (CMTime) -> CGAffineTransform,
        preset: Preset,
        hiddenFrom: CMTime?
    ) {
        func beforeHide(_ t: CMTime) -> Bool {
            guard let hiddenFrom else { return true }
            return CMTimeCompare(t, hiddenFrom) < 0
        }

        // v0.8: per-clip transforms / animations / opacity. For each clip:
        //   * Static transform (no animation): one setTransform call at clipStart.
        //   * Animated transform: sample at preset.frameRate within the animation's
        //     keyframe range and emit setTransform per sample. AVFoundation
        //     interpolates linearly between samples; sampling at the export's frame
        //     rate gives the user's eased timing without further engine work.
        //   * Static opacity: one setOpacity call at clipStart.
        //   * Animated opacity: sample similarly.
        //
        // Anchor at .zero with base+crop only (no user transform) so any chain segment
        // before the first transform/animation-bearing clip renders normally.
        // Sample interval: one frame at the preset's frame rate.
        let frameRate = max(1, preset.frameRate)
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(frameRate))

        for info in clipAnimations {
            // The clip's own source orientation and region, fixed for its whole window.
            // Its transform works in the frame it fills, the region if it has one.
            let renderSize = frame(info.clipStart).size
            let cropTransform = placement(info.clipStart)
            let baseOrIdentity = base(info.clipStart) ?? .identity
            let baseCombined = baseOrIdentity.concatenating(cropTransform)

            // ---- Transform ----
            if let anim = info.transformAnimation {
                // Sample at frame rate from clipStart + animStart to clipStart + animEnd.
                let animSpanStart = CMTimeAdd(info.clipStart, anim.startTime)
                let animSpanEnd = CMTimeAdd(info.clipStart, anim.endTime)
                var t = animSpanStart
                while CMTimeCompare(t, animSpanEnd) <= 0 {
                    let clipRelative = CMTimeSubtract(t, info.clipStart)
                    let value = anim.value(at: clipRelative) ?? info.transform ?? .identity
                    let combined = baseOrIdentity
                        .concatenating(value.resolved(in: renderSize))
                        .concatenating(cropTransform)
                    transforms.set(combined, at: t)
                    t = CMTimeAdd(t, frameDuration)
                }
                // Hold the final keyframe value for the rest of the clip.
                if CMTimeCompare(animSpanEnd, CMTimeAdd(info.clipStart, info.clipDuration)) < 0 {
                    let final = anim.value(at: anim.endTime) ?? info.transform ?? .identity
                    let combined = baseOrIdentity
                        .concatenating(final.resolved(in: renderSize))
                        .concatenating(cropTransform)
                    transforms.set(combined, at: animSpanEnd)
                }
            } else if let staticTransform = info.transform {
                let combined = baseOrIdentity
                    .concatenating(staticTransform.resolved(in: renderSize))
                    .concatenating(cropTransform)
                transforms.set(combined, at: info.clipStart)
            } else if CMTimeCompare(info.clipStart, .zero) > 0 {
                // Clip without transform but with opacity / animation — keep base+crop.
                transforms.set(baseCombined, at: info.clipStart)
            }

            // ---- Opacity ----
            // v0.10: every emitted opacity is multiplied by info.opacityFactor
            // (1.0 for non-Track-inner clips). This is how Track.opacity(_:)
            // propagates a fade across every clip in the track without
            // mutating per-clip storage.
            let factor = info.opacityFactor
            if let anim = info.opacityAnimation {
                let animSpanStart = CMTimeAdd(info.clipStart, anim.startTime)
                let animSpanEnd = CMTimeAdd(info.clipStart, anim.endTime)
                var t = animSpanStart
                while CMTimeCompare(t, animSpanEnd) <= 0, beforeHide(t) {
                    let clipRelative = CMTimeSubtract(t, info.clipStart)
                    let value = anim.value(at: clipRelative) ?? info.opacity ?? 1.0
                    layer.setOpacity(Float(value * factor), at: t)
                    t = CMTimeAdd(t, frameDuration)
                }
                if CMTimeCompare(animSpanEnd, CMTimeAdd(info.clipStart, info.clipDuration)) < 0, beforeHide(animSpanEnd) {
                    let final = anim.value(at: anim.endTime) ?? info.opacity ?? 1.0
                    layer.setOpacity(Float(final * factor), at: animSpanEnd)
                }
            } else if let staticOpacity = info.opacity {
                layer.setOpacity(Float(staticOpacity * factor), at: info.clipStart)
            } else if factor != 1.0 {
                // No per-clip opacity but the track applies a factor — emit it.
                layer.setOpacity(Float(factor), at: info.clipStart)
            }
        }
    }

    /// The span of composition time a track actually has media for: from its first
    /// non-empty segment's start to its last one's end. Leading empty edits (a parallel
    /// track that starts later) are excluded.
    private static func contentRange(of track: AVMutableCompositionTrack) -> CMTimeRange {
        let filled = track.segments.filter { !$0.isEmpty }
        guard let first = filled.first, let last = filled.last else { return .zero }
        let start = first.timeMapping.target.start
        return CMTimeRange(start: start, end: last.timeMapping.target.end)
    }

    /// Per-clip animation info collected during chain / parallel-track insertion.
    /// Consumed by `makeLayerInstruction` to emit setTransform / setOpacity calls.
    fileprivate struct ClipAnimationInfo: Sendable {
        let clipStart: CMTime
        let clipDuration: CMTime
        let transform: Transform?
        let transformAnimation: Animation<Transform>?
        let opacity: Double?
        let opacityAnimation: Animation<Double>?
        /// v0.10 per-track opacity. Inner clips inside a `Track.opacity(_:)` block
        /// inherit the track's factor; the engine multiplies the resolved opacity
        /// (static or animated) by this factor. Default `1.0`.
        let opacityFactor: Double

        init(
            clipStart: CMTime,
            clipDuration: CMTime,
            transform: Transform? = nil,
            transformAnimation: Animation<Transform>? = nil,
            opacity: Double? = nil,
            opacityAnimation: Animation<Double>? = nil,
            opacityFactor: Double = 1.0
        ) {
            self.clipStart = clipStart
            self.clipDuration = clipDuration
            self.transform = transform
            self.transformAnimation = transformAnimation
            self.opacity = opacity
            self.opacityAnimation = opacityAnimation
            self.opacityFactor = opacityFactor
        }
    }

    /// The aspect-fill scale + center transform applied to every layer before any slide offset.
    ///
    /// Uses the orientation of whichever source is on `track` at `time`; a track with no
    /// readable source falls back to its own `naturalSize`, taken as upright.
    private static func baseTransform(
        for track: AVMutableCompositionTrack,
        at time: CMTime,
        in size: CGSize,
        fit: Bool = false,
        orientations: OrientationSchedule
    ) -> CGAffineTransform? {
        if let orientation = orientations.orientation(for: track.trackID, at: time) {
            return fit ? orientation.fit(size) : orientation.fill(size)
        }
        return fit
            ? OrientationSchedule.aspectFit(track.naturalSize, into: size)
            : OrientationSchedule.aspectFill(track.naturalSize, into: size)
    }

    /// Translation offset (in render space) for the outgoing clip during a slide.
    /// The incoming clip uses the negation of this offset as its starting position.
    private static func slideOffset(
        direction: SlideDirection,
        renderSize: CGSize
    ) -> CGPoint {
        switch direction {
        case .fromLeft:   return CGPoint(x:  renderSize.width, y: 0)   // outgoing exits right
        case .fromRight:  return CGPoint(x: -renderSize.width, y: 0)   // outgoing exits left
        case .fromTop:    return CGPoint(x: 0, y:  renderSize.height)  // outgoing exits down
        case .fromBottom: return CGPoint(x: 0, y: -renderSize.height)  // outgoing exits up
        }
    }

    // MARK: - Per-clip volume

    /// One clip's audio, where it landed, and how loud it should play.
    ///
    /// Collected by ``insertVideoClip(_:videoTrack:audioTrack:at:preset:volumes:)``
    /// rather than by each build path, because that function is the single place
    /// that knows both the clip and the composition track its audio went into.
    /// The three build paths differ in how they lay clips out; none of them should
    /// have to re-derive this.
    struct ClipVolume {
        let track: AVMutableCompositionTrack
        let range: CMTimeRange
        let volume: Double
    }

    /// Mix parameters applying each clip's volume to the track its audio occupies.
    ///
    /// `setVolume(_:at:)` is a step, not a ramp: it holds until the next instruction
    /// on the same track. Clips sharing one composition track therefore need a step
    /// at each clip's start — including a step back to `1.0` for full-volume clips
    /// that follow a quieter one, which is why segments at `1.0` are not filtered out
    /// here. Filtering them is what would make the quiet clip's level bleed into its
    /// neighbour.
    private static func buildClipVolumeParams(_ volumes: [ClipVolume]) -> [AVMutableAudioMixInputParameters] {
        guard volumes.contains(where: { $0.volume != 1.0 }) else { return [] }

        var byTrack: [ObjectIdentifier: (track: AVMutableCompositionTrack, segments: [ClipVolume])] = [:]
        for v in volumes {
            byTrack[ObjectIdentifier(v.track), default: (v.track, [])].segments.append(v)
        }

        return byTrack.values.map { entry in
            let p = AVMutableAudioMixInputParameters(track: entry.track)
            for segment in entry.segments.sorted(by: { $0.range.start < $1.range.start }) {
                p.setVolume(Float(segment.volume), at: segment.range.start)
            }
            return p
        }
    }

    // MARK: - Audio crossfade for clip audio during transitions

    private static func buildClipAudioCrossfadeParams(
        placements: [Placement],
        audioTracks: [AVMutableCompositionTrack?],
        clipVolumes: [ClipVolume] = []
    ) -> [AVMutableAudioMixInputParameters] {
        var params: [AVMutableAudioMixInputParameters] = []
        for (idx, placement) in placements.enumerated() {
            guard let track = audioTracks[placement.trackIndex] else { continue }
            let p = AVMutableAudioMixInputParameters(track: track)

            // This clip's own level, if it set one. Crossfades ramp to and from this
            // rather than to full scale — otherwise a clip at 0.3 would jump to full
            // volume in the middle of a dissolve, which is the opposite of what a
            // crossfade is for.
            let level = Float(
                clipVolumes.first { $0.range.start == placement.timeRange.start }?.volume ?? 1.0
            )
            if level != 1.0 {
                p.setVolume(level, at: placement.timeRange.start)
            }

            // Fade in over this clip's head if the previous clip had an outgoing transition
            if idx > 0, let incoming = placements[idx - 1].transitionAfter {
                let inDur = incomingHead(of: incoming)
                let inRange = CMTimeRange(start: placement.timeRange.start, duration: inDur)
                p.setVolumeRamp(fromStartVolume: 0, toEndVolume: level, timeRange: inRange)
            }

            // Fade out over this clip's tail if it has an outgoing transition
            if let outgoing = placement.transitionAfter {
                let outDur = outgoingTail(of: outgoing)
                let outStart = CMTimeSubtract(placement.timeRange.end, outDur)
                let outRange = CMTimeRange(start: outStart, duration: outDur)
                p.setVolumeRamp(fromStartVolume: level, toEndVolume: 0, timeRange: outRange)
            }

            params.append(p)
        }
        return params
    }

    // MARK: - Background audio (shared between simple and transition paths)

    private static func buildBackgroundAudioMix(
        composition: AVMutableComposition,
        audioTracks: [AudioTrack],
        totalDuration: CMTime,
        clipAudioRanges: [CMTimeRange] = []
    ) async throws -> AVMutableAudioMix? {
        let params = try await buildBackgroundAudioMixParameters(
            composition: composition,
            audioTracks: audioTracks,
            totalDuration: totalDuration,
            clipAudioRanges: clipAudioRanges
        )
        guard !params.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        return mix
    }

    private static func buildBackgroundAudioMixParameters(
        composition: AVMutableComposition,
        audioTracks: [AudioTrack],
        totalDuration: CMTime,
        clipAudioRanges: [CMTimeRange] = []
    ) async throws -> [AVMutableAudioMixInputParameters] {

        // ---- Phase 1 — compute insertion ranges per track ----
        // We need each track's insertEnd to detect adjacent overlaps for v0.8 cross-
        // fades, so a pre-pass gathers asset durations + computed insert ranges before
        // any ramps are emitted. Tracks that fail to load or fall outside the
        // composition's window are recorded with `nil` insertion info so the ramp loop
        // can skip them but the index lines up with `audioTracks`.
        struct Insertion {
            let track: AudioTrack
            let bgAudioTrack: AVMutableCompositionTrack
            let insertionStart: CMTime
            let insertEnd: CMTime
        }
        var insertions: [Insertion?] = []
        insertions.reserveCapacity(audioTracks.count)

        for audioTrack in audioTracks {
            let audioAsset = AVURLAsset(url: audioTrack.url)
            let sourceTracks = try await audioAsset.loadTracks(withMediaType: .audio)
            guard let sourceAudioTrack = sourceTracks.first else {
                insertions.append(nil)
                continue
            }
            // v0.7: respect AudioTrack.startTime + .explicitDuration. Insertion is in
            // absolute composition time. Tracks starting at or past the composition's
            // end produce no audible output and are skipped.
            let insertionStart = audioTrack.startTime ?? .zero
            guard CMTimeCompare(insertionStart, totalDuration) < 0 else {
                insertions.append(nil)
                continue
            }
            guard let bgAudioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                insertions.append(nil)
                continue
            }
            let audioDuration = try await audioAsset.load(.duration)
            let availableWindow = CMTimeSubtract(totalDuration, insertionStart)
            var insertDuration = CMTimeMinimum(audioDuration, availableWindow)
            if let cap = audioTrack.explicitDuration {
                insertDuration = CMTimeMinimum(insertDuration, cap)
            }
            try bgAudioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: insertDuration),
                of: sourceAudioTrack,
                at: insertionStart
            )

            // v0.9.1 — pitch-preserving speed. Validate range, then scale the just-
            // inserted range to its target duration. The pitch algorithm is set per-mix
            // below in phase 2 (audioTimePitchAlgorithm lives on the input parameters,
            // not the composition track).
            var scaledDuration = insertDuration
            if audioTrack.speedRate != 1.0 {
                if audioTrack.speedRate < 0.25 || audioTrack.speedRate > 4.0 {
                    throw KadrError.invalidSpeed(audioTrack.speedRate)
                }
                scaledDuration = CMTimeMultiplyByFloat64(insertDuration, multiplier: 1.0 / audioTrack.speedRate)
                let insertedRange = CMTimeRange(start: insertionStart, duration: insertDuration)
                bgAudioTrack.scaleTimeRange(insertedRange, toDuration: scaledDuration)
            }

            insertions.append(Insertion(
                track: audioTrack,
                bgAudioTrack: bgAudioTrack,
                insertionStart: insertionStart,
                insertEnd: CMTimeAdd(insertionStart, scaledDuration)
            ))
        }

        // ---- Phase 2 — emit ramps with cross-fade overrides ----
        var audioMixParameters: [AVMutableAudioMixInputParameters] = []
        for (i, maybeIns) in insertions.enumerated() {
            guard let ins = maybeIns else { continue }
            let audioTrack = ins.track
            let insertionStart = ins.insertionStart
            let insertEnd = ins.insertEnd

            // v0.8 — Cross-fade detection. Find the cross-fade IN duration (driven by
            // the previous track's `crossfadeDuration` if it overlaps this one's start)
            // and OUT duration (driven by this track's `crossfadeDuration` if it
            // overlaps the next track's start). Both are clamped to the actual overlap
            // length so AVFoundation never sees a ramp crossing the segment boundary.
            var crossfadeIn: CMTime = .zero
            if i > 0, let prev = insertions[i - 1], let prevCfDur = prev.track.crossfadeDuration {
                if CMTimeCompare(prev.insertEnd, insertionStart) > 0 {
                    let overlap = CMTimeSubtract(prev.insertEnd, insertionStart)
                    crossfadeIn = CMTimeMinimum(prevCfDur, overlap)
                }
            }
            var crossfadeOut: CMTime = .zero
            if let cfDur = audioTrack.crossfadeDuration,
               i + 1 < insertions.count,
               let next = insertions[i + 1] {
                if CMTimeCompare(insertEnd, next.insertionStart) > 0 {
                    let overlap = CMTimeSubtract(insertEnd, next.insertionStart)
                    crossfadeOut = CMTimeMinimum(cfDur, overlap)
                }
            }

            let params = AVMutableAudioMixInputParameters(track: ins.bgAudioTrack)

            // v0.9.1 — pitch-preserving speed. Always set the algorithm (defaults to
            // .spectral); AVFoundation only honors it when scaleTimeRange has been
            // applied to the track, so the no-speed case is a harmless no-op.
            params.audioTimePitchAlgorithm = audioTrack.pitchAlgorithm.avAlgorithm

            if audioTrack.volumeLevel != 1.0 {
                params.setVolume(Float(audioTrack.volumeLevel), at: insertionStart)
            }

            // Effective fade-in: use crossfade-in if present, else user's fadeIn.
            // Cross-fade overrides the user-set fadeIn at this boundary so AVFoundation
            // doesn't see two ramps at the same time range.
            let effectiveFadeIn: CMTime = CMTimeCompare(crossfadeIn, .zero) > 0
                ? crossfadeIn
                : audioTrack.fadeInDuration
            if CMTimeCompare(effectiveFadeIn, .zero) > 0 {
                params.setVolumeRamp(
                    fromStartVolume: 0,
                    toEndVolume: Float(audioTrack.volumeLevel),
                    timeRange: CMTimeRange(start: insertionStart, duration: effectiveFadeIn)
                )
            }

            let effectiveFadeOut: CMTime = CMTimeCompare(crossfadeOut, .zero) > 0
                ? crossfadeOut
                : audioTrack.fadeOutDuration
            if CMTimeCompare(effectiveFadeOut, .zero) > 0 {
                let fadeStart = CMTimeSubtract(insertEnd, effectiveFadeOut)
                params.setVolumeRamp(
                    fromStartVolume: Float(audioTrack.volumeLevel),
                    toEndVolume: 0,
                    timeRange: CMTimeRange(start: fadeStart, duration: effectiveFadeOut)
                )
            }

            // Track which absolute composition-time ranges are already occupied by
            // engine-emitted ramps so user volumeRamps and ducking ramps don't collide.
            var occupiedRanges: [CMTimeRange] = []
            if CMTimeCompare(effectiveFadeIn, .zero) > 0 {
                occupiedRanges.append(CMTimeRange(start: insertionStart, duration: effectiveFadeIn))
            }
            if CMTimeCompare(effectiveFadeOut, .zero) > 0 {
                let fadeStart = CMTimeSubtract(insertEnd, effectiveFadeOut)
                occupiedRanges.append(CMTimeRange(start: fadeStart, duration: effectiveFadeOut))
            }

            if let duckLevel = audioTrack.duckingLevel {
                guard duckLevel >= 0 && duckLevel <= 1 else {
                    throw KadrError.invalidDuckingLevel(duckLevel)
                }
                applyDucking(
                    on: params,
                    baseVolume: audioTrack.volumeLevel,
                    duckLevel: duckLevel,
                    over: clipAudioRanges,
                    excluding: occupiedRanges
                )
                // Ducking adds its own ramps inside clipAudioRanges; record those so
                // user volumeRamps don't overlap.
                for clipRange in clipAudioRanges {
                    occupiedRanges.append(clipRange)
                }
            }

            // v0.8.3 — user-defined volume ramps. Track-relative times are offset to
            // absolute composition time. Skip any ramp that overlaps an
            // engine-emitted ramp (fadeIn / fadeOut / crossfade / ducking).
            for ramp in audioTrack.volumeRamps {
                let absStart = CMTimeAdd(insertionStart, ramp.range.start)
                let absRange = CMTimeRange(start: absStart, duration: ramp.range.duration)
                let collides = occupiedRanges.contains { existing in
                    rangesOverlap(existing, absRange)
                }
                if collides {
                    // Skip silently — overlapping ramps would crash AVFoundation.
                    continue
                }
                params.setVolumeRamp(
                    fromStartVolume: Float(ramp.startVolume),
                    toEndVolume: Float(ramp.endVolume),
                    timeRange: absRange
                )
                occupiedRanges.append(absRange)
            }

            audioMixParameters.append(params)
        }

        return audioMixParameters
    }

    /// Apply per-range ducking ramps on a music track's audio mix parameters.
    /// At each clip-audio range, fades the music down from `baseVolume` to `baseVolume * duckLevel`
    /// over a short window at the start, then back up at the end.
    ///
    /// Ducking ramps that overlap any range in `excluding` (typically the fade-in/fade-out
    /// ranges) are skipped — AVFoundation's audio mix parameters reject overlapping ramps.
    /// Whether two `CMTimeRange`s overlap by any positive amount. Adjacency
    /// (a.end == b.start) is treated as non-overlapping. Internal helper for v0.8.3
    /// volume-ramp collision detection.
    private static func rangesOverlap(_ a: CMTimeRange, _ b: CMTimeRange) -> Bool {
        return CMTimeCompare(a.start, b.end) < 0 && CMTimeCompare(b.start, a.end) < 0
    }

    private static func applyDucking(
        on params: AVMutableAudioMixInputParameters,
        baseVolume: Double,
        duckLevel: Double,
        over ranges: [CMTimeRange],
        excluding excludedRanges: [CMTimeRange] = []
    ) {
        let rampDuration = CMTime(seconds: 0.1, preferredTimescale: 600)
        let baseFloat = Float(baseVolume)
        let duckedFloat = Float(baseVolume * duckLevel)

        func overlapsAnyExcluded(_ range: CMTimeRange) -> Bool {
            for excluded in excludedRanges {
                if CMTimeRangeGetIntersection(range, otherRange: excluded).duration > .zero {
                    return true
                }
            }
            return false
        }

        for range in ranges {
            // Skip ranges shorter than 2× ramp (no useful duck window)
            if CMTimeCompare(range.duration, CMTimeMultiplyByFloat64(rampDuration, multiplier: 2.0)) <= 0 {
                continue
            }
            // Ramp down at the start
            let downRange = CMTimeRange(start: range.start, duration: rampDuration)
            if !overlapsAnyExcluded(downRange) {
                params.setVolumeRamp(
                    fromStartVolume: baseFloat,
                    toEndVolume: duckedFloat,
                    timeRange: downRange
                )
            }
            // Ramp up at the end
            let upStart = CMTimeSubtract(range.end, rampDuration)
            let upRange = CMTimeRange(start: upStart, duration: rampDuration)
            if !overlapsAnyExcluded(upRange) {
                params.setVolumeRamp(
                    fromStartVolume: duckedFloat,
                    toEndVolume: baseFloat,
                    timeRange: upRange
                )
            }
        }
    }

    // MARK: - VideoClip insertion

    /// Insert a clip, returning where its audio landed and how loud it should play.
    ///
    /// `@discardableResult` so the paths that do not mix audio are untouched. This is
    /// the only function that knows both the clip and the composition track its audio
    /// went into, which is why the volume record is produced here rather than
    /// re-derived by each of the three build paths.
    @discardableResult
    private static func insertVideoClip(
        _ clip: VideoClip,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        at insertionPoint: inout CMTime,
        preset: Preset
    ) async throws -> ClipVolume? {
        var assetURL = clip.url

        if clip.isReversed {
            assetURL = try await ReverseProcessor.reverse(videoAt: assetURL, trim: clip.trimRange)
        }

        // Filters and compositors are not applied here: since 1.5 every route that
        // inserts a clip with them draws in `KadrVideoCompositor`, which runs them per
        // frame (`LayerWork`). Reversal stays a pre-render, so they see reversed frames.

        let asset = AVURLAsset(url: assetURL)
        let assetDuration = try await asset.load(.duration)

        let sourceRange: CMTimeRange
        if let trimRange = clip.trimRange {
            // The reversed copy holds only the trimmed part.
            sourceRange = clip.isReversed ? CMTimeRange(start: .zero, duration: trimRange.duration) : trimRange
        } else {
            sourceRange = CMTimeRange(start: .zero, duration: assetDuration)
        }

        if clip.speedRate != 1.0 && (clip.speedRate < 0.25 || clip.speedRate > 4.0) {
            throw KadrError.invalidSpeed(clip.speedRate)
        }

        let videoEndBefore = end(of: videoTrack)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        if let sourceVideoTrack = videoTracks.first {
            try videoTrack.insertTimeRange(sourceRange, of: sourceVideoTrack, at: insertionPoint)
        }

        var didInsertAudio = false
        if !clip.isMuted, let audioTrack {
            let sourceAudioTracks = try await asset.loadTracks(withMediaType: .audio)
            if let sourceAudioTrack = sourceAudioTracks.first {
                try audioTrack.insertTimeRange(sourceRange, of: sourceAudioTrack, at: insertionPoint)
                didInsertAudio = true
            }
        }

        if let replacementAudioURL = clip.replacementAudioURL, let audioTrack {
            let audioAsset = AVURLAsset(url: replacementAudioURL)
            let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
            if let sourceAudioTrack = audioTracks.first {
                let audioDuration = try await audioAsset.load(.duration)
                let clipDuration = sourceRange.duration
                let insertDuration = CMTimeMinimum(audioDuration, clipDuration)
                try audioTrack.insertTimeRange(
                    CMTimeRange(start: .zero, duration: insertDuration),
                    of: sourceAudioTrack,
                    at: insertionPoint
                )
                didInsertAudio = true
            }
        }

        // Apply speed: scale the just-inserted segment to its target duration.
        // scaleTimeRange on a track preserves the inserted media but changes its playback rate.
        var advance: CMTime
        if let curve = clip.speedCurve {
            // Speed curve takes precedence over flat speedRate. Discretize the curve into
            // piecewise-linear segments and emit one scaleTimeRange per segment. Each
            // segment's source range is in the inserted-media coordinate space (same as
            // sourceRange before scaling), shifted by the insertionPoint.
            let segments = SpeedCurveSampler.discretize(
                curve: curve,
                sourceDuration: sourceRange.duration
            )
            var segmentCursor = insertionPoint
            for segment in segments {
                let segInsertedRange = CMTimeRange(start: segmentCursor, duration: segment.sourceRange.duration)
                videoTrack.scaleTimeRange(segInsertedRange, toDuration: segment.targetDuration)
                audioTrack?.scaleTimeRange(segInsertedRange, toDuration: segment.targetDuration)
                segmentCursor = CMTimeAdd(segmentCursor, segment.targetDuration)
            }
            // Read the length back from the track rather than trusting the sum of the
            // targets: AVFoundation rounds each scaled segment, and over dozens of them
            // the track can end a tick later. Placing the next clip, or ending the last
            // instruction, a tick short of the track makes the video composition invalid
            // ("could not be composed", -11841). Insertion shifts anything after the
            // clip, so the track grew by exactly the clip's length past where it was.
            let videoEndAfter = end(of: videoTrack)
            let measured = CMTimeSubtract(videoEndAfter, CMTimeMaximum(videoEndBefore, insertionPoint))
            advance = videoTracks.isEmpty || !measured.isNumeric || measured <= .zero
                ? CMTimeSubtract(segmentCursor, insertionPoint)
                : measured
        } else if clip.speedRate != 1.0 {
            // Flat speed: scale by 1/rate. Single CMTime → Float64 multiply is unavoidable.
            let targetDuration = CMTimeMultiplyByFloat64(sourceRange.duration, multiplier: 1.0 / clip.speedRate)
            let insertedRange = CMTimeRange(start: insertionPoint, duration: sourceRange.duration)
            videoTrack.scaleTimeRange(insertedRange, toDuration: targetDuration)
            audioTrack?.scaleTimeRange(insertedRange, toDuration: targetDuration)
            advance = targetDuration
        } else {
            advance = sourceRange.duration
        }

        if !clip.freezeFrames.isEmpty, let sourceVideoTrack = videoTracks.first {
            let frozen = try await insertFreezeFrames(
                clip.freezeFrames,
                of: sourceVideoTrack,
                videoTrack: videoTrack,
                audioTrack: didInsertAudio ? audioTrack : nil,
                clipStart: insertionPoint,
                playedLength: advance
            )
            let measured = CMTimeSubtract(end(of: videoTrack), CMTimeMaximum(videoEndBefore, insertionPoint))
            advance = measured.isNumeric && measured > .zero ? measured : CMTimeAdd(advance, frozen)
        }

        let placedRange = CMTimeRange(start: insertionPoint, duration: advance)
        insertionPoint = CMTimeAdd(insertionPoint, advance)

        // Only clips that actually put audio on the track get a volume record.
        // A clip whose source has no audio track (or whose replacement file does)
        // has no segment to attenuate — recording one anyway would attach mix
        // parameters to an empty track. See removeEmptyAudioTracks / issue #201.
        guard didInsertAudio, let audioTrack else { return nil }
        return ClipVolume(track: audioTrack, range: placedRange, volume: clip.volumeLevel)
    }

    /// Holds a frame of the clip just inserted at `clipStart` for each of `freezes`.
    ///
    /// Each freeze inserts one source frame where it falls and stretches it to the
    /// freeze's length, pushing the rest of the clip later; the audio gets silence of
    /// the same length. A freeze's time counts the clip as it plays (after trim and
    /// speed) but not earlier freezes, so they are placed in time order, each shifted
    /// by those before it. A time at or past the clip's end holds the last frame.
    ///
    /// - Returns: The total length added.
    private static func insertFreezeFrames(
        _ freezes: [FreezeFrame],
        of sourceVideoTrack: AVAssetTrack,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        clipStart: CMTime,
        playedLength: CMTime
    ) async throws -> CMTime {
        let minFrame = (try? await sourceVideoTrack.load(.minFrameDuration)) ?? .invalid
        let frame = minFrame.isNumeric && minFrame > .zero ? minFrame : CMTime(value: 1, timescale: 30)
        var added = CMTime.zero
        for freeze in freezes.sorted(by: { $0.time < $1.time }) {
            let offset = CMTimeClampToRange(freeze.time, range: CMTimeRange(start: .zero, duration: playedLength))
            let at = CMTimeAdd(CMTimeAdd(clipStart, offset), added)
            // The frame showing at `at`, or the last one when the freeze is at the end.
            let contentEnd = CMTimeAdd(CMTimeAdd(clipStart, playedLength), added)
            let lookup = CMTimeMinimum(at, CMTimeSubtract(contentEnd, CMTime(value: 1, timescale: 600)))
            guard let segment = videoTrack.segment(forTrackTime: lookup), !segment.isEmpty else { continue }
            let mapping = segment.timeMapping
            let progress = CMTimeGetSeconds(CMTimeSubtract(lookup, mapping.target.start))
                / max(CMTimeGetSeconds(mapping.target.duration), .ulpOfOne)
            var source = CMTimeAdd(
                mapping.source.start,
                CMTimeMultiplyByFloat64(mapping.source.duration, multiplier: max(0, min(1, progress)))
            )
            source = CMTimeMinimum(source, CMTimeMaximum(mapping.source.start, CMTimeSubtract(mapping.source.end, frame)))
            let held = CMTimeRange(start: source, duration: CMTimeMinimum(frame, mapping.source.duration))
            try videoTrack.insertTimeRange(held, of: sourceVideoTrack, at: at)
            videoTrack.scaleTimeRange(CMTimeRange(start: at, duration: held.duration), toDuration: freeze.duration)
            if let audioTrack, at < end(of: audioTrack) {
                audioTrack.insertEmptyTimeRange(CMTimeRange(start: at, duration: freeze.duration))
            }
            added = CMTimeAdd(added, freeze.duration)
        }
        return added
    }

    /// Where `track`'s last segment ends, empty edits included; `.zero` for a track
    /// with nothing on it. (`timeRange` is invalid for an empty track.)
    private static func end(of track: AVMutableCompositionTrack) -> CMTime {
        track.segments.last?.timeMapping.target.end ?? .zero
    }

    // MARK: - ImageClip insertion (multi-clip context)

    /// The size to encode an image laid out in a region, or fitted, at, or `nil` for
    /// the preset's frame.
    ///
    /// The encoder crops an image to the size it's given, and the layout then fills or
    /// fits that into the region. So the image is encoded at its own shape: just
    /// covering the region to fill it, as a video's frame would, and inside it to fit.
    /// One with a ``ImageClip/background(_:)`` colour keeps the region's shape, the
    /// colour around it.
    static func encodedSize(of clip: ImageClip, preset: Preset) -> CGSize? {
        guard clip.region != nil || clip.fitBackground != nil else { return nil }
        let frame = (clip.region ?? .full).rect(in: preset.resolution).size
        let picture = clip.image.size
        guard clip.backgroundColor == nil, picture.width > 0, picture.height > 0 else { return frame }
        let across = frame.width / picture.width, down = frame.height / picture.height
        let scale = clip.fitBackground != nil ? min(across, down) : max(across, down)
        return CGSize(width: picture.width * scale, height: picture.height * scale)
    }

    private static func insertImageClip(
        _ clip: ImageClip,
        videoTrack: AVMutableCompositionTrack,
        audioTrack: AVMutableCompositionTrack?,
        at insertionPoint: inout CMTime,
        preset: Preset
    ) async throws {
        // With an alpha channel the image is kept in a movie.
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(transparent ? "mov" : "mp4")

        _ = try await ImageEncoder.encode(
            image: clip.image,
            background: clip.backgroundColor,
            duration: clip.duration,
            preset: preset,
            size: encodedSize(of: clip, preset: preset),
            audioURL: nil,
            to: tempURL
        )
        // Kept until the composition that reads it is released.
        TemporaryFiles.current?.add(tempURL)

        let tempAsset = AVURLAsset(url: tempURL)
        let tempDuration = try await tempAsset.load(.duration)
        let tempVideoTracks = try await tempAsset.loadTracks(withMediaType: .video)

        if let sourceTempTrack = tempVideoTracks.first {
            try videoTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: tempDuration),
                of: sourceTempTrack,
                at: insertionPoint
            )
        }

        if let clipAudioURL = clip.audioURL, let audioTrack {
            let audioAsset = AVURLAsset(url: clipAudioURL)
            let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
            if let sourceAudioTrack = audioTracks.first {
                let audioDuration = try await audioAsset.load(.duration)
                let insertDuration = CMTimeMinimum(audioDuration, tempDuration)
                try audioTrack.insertTimeRange(
                    CMTimeRange(start: .zero, duration: insertDuration),
                    of: sourceAudioTrack,
                    at: insertionPoint
                )
            }
        }

        insertionPoint = CMTimeAdd(insertionPoint, tempDuration)
    }
}
