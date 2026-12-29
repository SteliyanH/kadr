# Kadr — Design Document

## Scope Lock (v0.1)

Kadr v0.1 does image-to-video composition (single, paired, slideshow), video merging, reverse, trim, muted+audio-replace, and H.264/HEVC export with social presets (Reels, Square, Cinema) — accessed via a declarative DSL with async/await throughout. Nothing else ships in v0.1.

## API Examples

```swift
import Kadr
import Foundation

@available(iOS 16, macOS 13, *)
func apiValidationExamples() async throws {
    let heroImage = PlatformImage()
    let image1 = PlatformImage()
    let image2 = PlatformImage()
    let image3 = PlatformImage()
    let image4 = PlatformImage()
    let musicURL = URL(fileURLWithPath: "/tmp/music.mp3")
    let narrationURL = URL(fileURLWithPath: "/tmp/narration.mp3")
    let audio1URL = URL(fileURLWithPath: "/tmp/a1.mp3")
    let audio2URL = URL(fileURLWithPath: "/tmp/a2.mp3")
    let audio3URL = URL(fileURLWithPath: "/tmp/a3.mp3")
    let newMusicURL = URL(fileURLWithPath: "/tmp/new.mp3")
    let clipURL = URL(fileURLWithPath: "/tmp/clip.mov")
    let clip1URL = URL(fileURLWithPath: "/tmp/clip1.mov")
    let clip2URL = URL(fileURLWithPath: "/tmp/clip2.mov")
    let clip3URL = URL(fileURLWithPath: "/tmp/clip3.mov")
    let longClipURL = URL(fileURLWithPath: "/tmp/long.mov")
    let outputURL = URL(fileURLWithPath: "/tmp/out.mp4")

    // 1. Hello world
    _ = try await Video {
        ImageClip(heroImage, duration: 5.0)
    }
    .audio(url: musicURL)
    .export(to: outputURL)

    // 2. Slideshow
    _ = try await Video {
        ImageClip(image1)
        ImageClip(image2)
        ImageClip(image3)
        ImageClip(image4)
    }
    .audio(url: narrationURL)
    .export(to: outputURL)

    // 3. Paired clips
    _ = try await Video {
        ImageClip(image1).withAudio(audio1URL)
        ImageClip(image2).withAudio(audio2URL)
        ImageClip(image3).withAudio(audio3URL)
    }
    .export(to: outputURL)

    // 4. Silent sequence with explicit durations
    _ = try await Video {
        ImageClip(image1, duration: 2.0)
        ImageClip(image2, duration: 3.0)
        ImageClip(image3, duration: 1.5)
    }
    .export(to: outputURL)

    // 5. Merge existing videos
    _ = try await Video {
        VideoClip(url: clip1URL)
        VideoClip(url: clip2URL)
        VideoClip(url: clip3URL)
    }
    .export(to: outputURL)

    // 6. Reverse a clip
    _ = try await Video {
        VideoClip(url: clipURL).reversed()
    }
    .export(to: outputURL)

    // 7. Trim to range
    _ = try await Video {
        VideoClip(url: clipURL).trimmed(to: 5...20)
    }
    .export(to: outputURL)

    // 8. Replace audio
    _ = try await Video {
        VideoClip(url: clipURL).muted()
    }
    .audio(url: newMusicURL)
    .export(to: outputURL)

    // 9. Multi-clip with transition
    _ = try await Video {
        VideoClip(url: clip1URL).trimmed(to: 0...10)
        Transition.fade(duration: 0.5)
        VideoClip(url: clip2URL).trimmed(to: 0...10)
    }
    .preset(.reelsAndShorts)
    .export(to: outputURL)

    // 10. Export with progress stream
    let exporter = Video {
        VideoClip(url: longClipURL)
    }
    .preset(.cinema)
    .exporter(to: outputURL)

    for try await progress in exporter.run() {
        _ = progress.fractionCompleted
        _ = progress.estimatedTimeRemaining
    }
}
```

## Migration: Old API → Kadr

| Old API | Kadr equivalent |
|---|---|
| `generate(... .single, ...)` | `Video { ImageClip(img) }.audio(url:).export(to:)` |
| `generate(... .multiple, ...)` | `Video { pairs.map { ImageClip($0.img).withAudio($0.audio) } }.export(to:)` |
| `generate(... .singleAudioMultipleImage, ...)` | `Video { images.map { ImageClip($0) } }.audio(url:).export(to:)` |
| `mergeMovies(videoURLs:)` | `Video { urls.map { VideoClip(url: $0) } }.export(to:)` |
| `reverseVideo(fromVideo:)` | `Video { VideoClip(url:).reversed() }.export(to:)` |
| `splitVideo(withURL:atStartTime:andEndTime:)` | `Video { VideoClip(url:).trimmed(to: s...e) }.export(to:)` |
| `mergeVideoWithAudio(videoUrl:audioUrl:)` | `Video { VideoClip(url:).muted() }.audio(url:).export(to:)` |

**Key insight:** 7 imperative public functions → 3 DSL primitives + modifiers.

## v0.5 design — Custom Compositors

Foundation feature for v0.5.0. A `Compositor` is user code that processes a single per-clip frame. Built-in compositors (per-clip crop, alpha-mask crop) consume the same protocol the public API exposes.

**Public surface**

```swift
public struct CompositorContext: Sendable {
    public let time: CMTime          // composition time of this frame
    public let renderSize: CGSize    // engine's render canvas in pixels
}

public protocol Compositor: Sendable {
    func process(image: CIImage, context: CompositorContext) -> CIImage
}

extension VideoClip {
    public func compositor(_ compositor: any Compositor) -> VideoClip
    public func compositor(_ body: @Sendable @escaping (CIImage, CompositorContext) -> CIImage) -> VideoClip
}
```

**Key decisions and rationale**

| Decision | Choice | Why |
|---|---|---|
| Pixel format | `CIImage` in / out | Composes with the existing `CIFilter` pipeline (`applyingCIFiltersWithHandler`). Lazy + GPU-backed. `CGImage` would force eager rasterization per frame and break GPU continuity. |
| Synchronicity | Synchronous return | The engine wraps the call in `applyingCIFiltersWithHandler` for the async finish. Per-frame `async` is a footgun (export rate × clip-fps = blocking work); implementers preload state at construction. |
| Concurrency | Protocol declared `Sendable`; `CIImage` is `Sendable` on iOS 14+ / macOS 11+ | Required for the engine's actor crossings. |
| Pipeline order | Per-clip pre-render, **after** `Filter`s | Filters are predictable color ops; compositors are arbitrary user code. Order: filter → compositor → composition assembly. Implementation generalizes the existing `FilterProcessor` pre-render into a "passes" pipeline. |
| Surface shape | Both protocol and closure | Protocol for reusable / named / testable compositors (used by the built-in crop + mask). Closure for ad-hoc use; wraps a closure-based conformance internally. |
| Context | Struct (`CompositorContext`) | Lets us add fields (`clipDuration`, `clipIndex`, etc.) later without breaking the protocol. |

**Out of scope for v0.5**

Multi-track / multi-input compositors (e.g., a compositor that blends two source images, like a custom transition) require the lower-level `AVVideoCompositing` path. Land with v0.6's multi-track timeline.

**Migration path for built-in features**

The v0.5 per-clip `VideoClip.crop(at:size:anchor:)` and `VideoClip.mask(_:)` ship as named built-ins on top of the same `Compositor` protocol — Tier 3 of the v0.5 plan.

## v0.6 design — Multi-Track Timeline

DSL evolution to support parallel tracks. Fully additive: every v0.5 single-track composition continues to compile and behave identically.

**Hybrid DSL — three shapes from least to most explicit**

```swift
// 1. Top-level chain (unchanged from v0.5)
Video {
    VideoClip(url: a).trimmed(to: 0...5)
    Transition.fade(duration: 0.5)
    VideoClip(url: b).trimmed(to: 0...5)
}

// 2. .at(time:) — single floating overlay
Video {
    VideoClip(url: a).trimmed(to: 0...10)            // main track
    VideoClip(url: pip).trimmed(to: 0...3)
        .at(time: 2.0)                                // floats over the main at t=2s
}

// 3. Track { } — grouped parallel sub-timeline
Video {
    VideoClip(url: a).trimmed(to: 0...10)            // main track
    Track(at: 2.0) {                                  // parallel track starting at t=2s
        VideoClip(url: pipA).trimmed(to: 0...2)
        VideoClip(url: pipB).trimmed(to: 0...2)
    }
}
```

Top-level clips without `.at(...)` form an implicit "main track" — current v0.5 behavior. Clips with `.at(...)` and `Track {}` blocks become parallel video tracks anchored at the declared time.

**Key decisions and rationale**

| Decision | Choice | Why |
|---|---|---|
| DSL shape | Hybrid: top-level chain + `.at(time:)` + `Track {}` | Smallest change for v0.5 users (no breaking change); `.at(time:)` covers PiP with one modifier; `Track {}` covers grouped sub-timelines. Each shape's call site reads exactly as much complexity as the use case requires. |
| Layer ordering | Declaration order = render order (later on top) | Symmetry with `Video.overlay(_:)` which already chains this way. Explicit z-order can land later if needed. |
| Multi-input API | New `MultiInputCompositor` protocol (separate from v0.5's `Compositor`) | Additive; v0.5 single-input conformers stay source-compatible. Single protocol enriched with `[CIImage]` would have been a breaking change. |
| Default track blend | Alpha-composite later-over-earlier | Most-expected default for layered video. Custom blending (e.g., subject + plate, custom transitions) attaches via `MultiInputCompositor`. |
| Audio model | Unchanged | `Video.audio { AudioTrack }` already supports parallel audio tracks. Clips inside `Track {}` contribute their clip audio same as top-level. Don't force unrelated nesting. |
| Engine path | `AVVideoCompositing` for multi-track; `applyingCIFiltersWithHandler` fast path stays for single-track | Apple's lower-level path is needed for multi-source blending. Single-track compositions don't pay for it. |

**Public surface sketch**

```swift
public struct Track: Sendable {
    public init(at time: CMTime, @VideoBuilder _ content: () -> [any Clip])
    public init(at time: TimeInterval, @VideoBuilder _ content: () -> [any Clip])
}

public extension VideoClip {
    func at(time: CMTime) -> VideoClip
    func at(time: TimeInterval) -> VideoClip
}

public protocol MultiInputCompositor: Sendable {
    func process(images: [CIImage], context: CompositorContext) -> CIImage
}

public extension Video {
    func compositor(_ compositor: any MultiInputCompositor) -> Video    // Composition-wide multi-track blender
}
```

**Out of scope for v0.6**

- kadr-ui's multi-lane `TimelineView` — kadr-ui v0.5+, lands after kadr v0.6 ships
- Automatic time-aware compositor selection (e.g., "use this compositor only between t=2s and t=5s") — could land in v0.6.x if needed; v0.6 keeps the engine attaching one global multi-track blender

## v0.7 design — Multi-track polish & audio timing

Closes the v0.6 deferrals on transitions-in-chain and time-ranged compositors, adds named Tracks for downstream tooling, and introduces the first real audio timing controls. Fully additive — every v0.6 composition continues to compile and behave identically.

**Four shipped items**

```swift
// 1. Track(name:) — public label for tooling
Video {
    VideoClip(url: main).trimmed(to: 0...10)
    Track(at: 2.0, name: "B-Roll") {
        VideoClip(url: alt).trimmed(to: 0...3)
    }
}

// 2. Transitions in the implicit chain alongside multi-track parallel clips
//    (closes v0.6 deferral — was rejected with KadrError.notYetImplemented)
Video {
    VideoClip(url: a).trimmed(to: 0...5)
    Transition.dissolve(duration: 0.5)
    VideoClip(url: b).trimmed(to: 0...5)
    Track(at: 1.0) { VideoClip(url: pip).trimmed(to: 0...3) }
}

// 3. Time-ranged compositor selection
Video { ... }
    .compositor(MultiplyBlend(), during: 2.0...5.0)   // active only in that window

// 4. AudioTrack timing — sound effects pinned to a moment
Video { ... }
    .audio {
        AudioTrack(url: musicURL)                          // plays full composition
        AudioTrack(url: sfxURL).at(time: 3.0).duration(1.5) // SFX from t=3s, capped 1.5s
    }
```

**Key decisions and rationale**

| Decision | Choice | Why |
|---|---|---|
| Chain-with-transitions in multi-track | Pre-render the chain to a temp `.mp4`, insert as a single piece on the main video track | Mirrors the existing v0.6 tier-4c Tracks-with-transitions pre-render. Reuses the single-track-with-transitions builder path that already works. Avoids extending the multi-track assembler's cursor model to handle alternating transition tracks alongside parallel ones — disproportionate engineering cost for what's a minor convenience over the documented `Track { }` workaround. |
| Compositor time window | Single `during: CMTimeRange?` parameter on `Video.compositor(_:during:)` | One global compositor with one optional window. No multiplexing-by-time of multiple compositors — keeps the engine simple. Outside the window, default `AlphaCompositeBlender` runs. CMTime + TimeInterval overloads matching the rest of the API. |
| Audio timing storage | New `startTime: CMTime?` and `explicitDuration: CMTime?` on `AudioTrack` (both optional) | `nil` = current behavior (plays full asset, starts at t=0). `.at(time:)` and `.duration(_:)` modifiers populate them. `nil` defaults preserve every v0.6 audio call site. |
| Audio insertion in engine | `audio.startTime ?? .zero` for insertion time; `min(explicitDuration ?? compositionEnd, compositionEnd - startTime)` for length | Single helper threads through both the standard chain path and `buildMultiTrack`'s audio path. Volume / fade / ducking automation timing shifts to the new window. |
| Named Tracks | Stored `name: String?` (default nil), three new init overloads | kadr-ui v0.5.x already auto-generates "Track 1" / "Track 2"; named Tracks let consumers pass through real labels. Source-compatible. |

**Public surface sketch**

```swift
public struct Track: Clip, Sendable {
    public let name: String?
    public init(name: String?, @VideoBuilder _ content: () -> [any Clip])
    public init(at time: CMTime, name: String? = nil, @VideoBuilder _ content: () -> [any Clip])
    public init(at time: TimeInterval, name: String? = nil, @VideoBuilder _ content: () -> [any Clip])
}

public struct AudioTrack: Sendable {
    public let startTime: CMTime?
    public let explicitDuration: CMTime?
    public func at(time: CMTime) -> AudioTrack
    public func at(time: TimeInterval) -> AudioTrack
    public func duration(_ duration: CMTime) -> AudioTrack
    public func duration(_ duration: TimeInterval) -> AudioTrack
}

public extension Video {
    func compositor(_ compositor: any MultiInputCompositor, during range: CMTimeRange) -> Video
    func compositor(_ compositor: any MultiInputCompositor, during range: ClosedRange<TimeInterval>) -> Video
    // The existing `compositor(_:)` (no range) keeps working — equivalent to "active for the full composition".
}
```

**Tier breakdown**

- **Tier 0** *(this RFC)* — design doc only.
- **Tier 1** — `Track(name:)` + close transitions-in-chain deferral. Generalize `preRenderTrackToTempFile` → `preRenderClipsToTempFile`. Lift the rejection in `buildMultiTrack`. Bundled because both are small and engine-localized.
- **Tier 2** — Time-ranged compositor selection. Engine work in `Video` storage and `KadrVideoCompositor.startRequest`.
- **Tier 3** — AudioTrack timing. Modifiers + storage + engine assembly + edge-case tests. Largest tier.
- **Tier 4** — Release prep: ROADMAP, CHANGELOG, develop → main, tag, release.

**Out of scope for v0.7**

- Multiple compositors multiplexed by time window (chain of `(compositor, range)` pairs). One global compositor with one optional window only.
- Audio cross-fades on `AudioTrack` boundaries (volume + fades exist; cross-fades between two tracks at the same time slot are not v0.7). *(closed in v0.8 — see below)*
- Audio `.speed(_:)` (clip-side speed exists; audio-track-side speed is bigger work). *(staged for v0.9)*
- Per-Track compositor overrides — global only.

## v0.8 design — Animation & Transform

The last feature cycle before v1.0. Foundational additions that would be breaking if they landed after semver lock — per-clip transform, keyframe animations on every animatable property, animated text overlays. Plus audio cross-fades on `AudioTrack` boundaries to round out the audio surface.

**Hybrid surface — declarative on top of result-builder DSL**

```swift
// 1. Per-clip Transform (static — apply uniformly across the clip's duration)
Video {
    VideoClip(url: a)
        .trimmed(to: 0...5)
        .transform(Transform(scale: 0.5, anchor: .topRight))   // PiP in the corner
}

// 2. Keyframe-animated Transform — Ken Burns zoom-pan
Video {
    ImageClip(photo, duration: 5.0)
        .transform(.identity, animation:
            .keyframes([
                .at(0.0, value: Transform(scale: 1.0, center: .normalized(x: 0.5, y: 0.5))),
                .at(5.0, value: Transform(scale: 1.3, center: .normalized(x: 0.6, y: 0.4))),
            ], timing: .easeInOut)
        )
}

// 3. Animated TextOverlay — fade-by-letter title reveal
Video { ... }
    .overlay(
        TextOverlay("MY MOVIE", style: titleStyle)
            .position(.center)
            .animation(.fadeByLetter(duration: 1.5))   // pre-built reveal recipe
    )

// 4. Audio cross-fade on AudioTrack boundaries
Video { ... }
    .audio {
        AudioTrack(url: musicA).at(time: 0).duration(8.0)
        AudioTrack(url: musicB).at(time: 7.0).crossfade(1.0)  // 1s overlap fades A→B
    }
```

**Key decisions and rationale**

| Decision | Choice | Why |
|---|---|---|
| Transform shape | `Transform(center: Position, rotation: Double, scale: Double, anchor: Anchor)` value type | Reuses existing `Position` / `Anchor` from v0.3's overlay surface. Same coordinate space (normalized + pixel + percent + named anchors) so consumers don't relearn. Single value type covers static and animated cases. |
| Keyframe API | `Animation<T>` value type + `Animatable` protocol on conforming types | Generic on the animated property type (`Transform`, `Double` for opacity, `Filter.intensity`). User-supplied keyframe arrays + timing functions. Engine evaluates per-frame in the existing `KadrVideoCompositor` path. |
| Timing functions | Built-in `.linear` / `.easeIn` / `.easeOut` / `.easeInOut` / `.cubicBezier(p1, p2)` / `.custom((Double) -> Double)` | Mirrors CAMediaTimingFunction's surface; covers the 90% case. Custom closure form is the escape hatch. |
| Animated text | `TextOverlay.animation(any TextAnimation)` + built-in recipes (`.fadeByLetter`, `.slideIn`, `.scaleUp`) | CALayer-backed render path under the hood (the recipe builds a `CATextLayer` + `[CAAnimation]`). Static `TextOverlay`s without animation continue to use the existing fast path. |
| Engine — text rendering | Use `AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer:in:)` for the export path (animated text); `AVSynchronizedLayer` for preview consumers (kadr-ui). | Apple's intended path for animated text. Export-only at the engine level (matches what overlays already do — kadr-ui handles preview overlay rendering separately). |
| Audio cross-fades | `AudioTrack.crossfade(_ duration: CMTime/TimeInterval)` modifier — declares "fade out over `duration` from the end of *this* track, fade in over `duration` to the start of the *next* track in declaration order"  | Symmetric ramps on both sides of the boundary. Doesn't require pairing tracks explicitly; declaration order + `.at(time:)` overlaps determine which is "next". Engine emits matching volume ramps via `AVMutableAudioMixInputParameters`. |
| Animation evaluation | Engine evaluates animations at composition time, not at frame time. `KadrVideoCompositor.process` reads the current request's `compositionTime` and asks each animatable for its interpolated value. | Frame-accurate without a per-frame allocation pass. Same pattern as v0.7's time-windowed compositor selection. |
| `Transform.identity` constant | Yes — a public static for "no transform" so callers can pass `.identity` when they want only animation, no static base | Avoids the "what if I want animation only" awkwardness. Identity == `Transform(center: .normalized(x: 0.5, y: 0.5), rotation: 0, scale: 1, anchor: .center)`. |
| **Animation timing semantics** | **Clip-relative.** A `Keyframe.at(0.0, value: ...)` on a clip's animation means "the clip's first visible frame," not "composition t=0." Engine maps to absolute time at evaluation: `absoluteTime = clip.absoluteStart + keyframe.time`. Same rule applies to chain clips, `.at(time:)` free-floaters, and clips inside `Track {}` blocks. | Foundational decision — **must be locked in v0.8.0 because flipping later is breaking.** Matches CAAnimation's contract (timing relative to layer's lifetime). Reads naturally: `.keyframes([.at(0.0, ...), .at(2.0, ...)])` describes "what happens during this clip's first 2 seconds," regardless of where the clip lands on the composition timeline. |

**Public surface sketch**

```swift
public struct Transform: Sendable, Equatable {
    public var center: Position
    public var rotation: Double      // radians; positive = CCW
    public var scale: Double         // uniform; 1.0 = unchanged
    public var anchor: Anchor        // pivot for rotation + scale

    public init(center: Position = .normalized(x: 0.5, y: 0.5),
                rotation: Double = 0,
                scale: Double = 1,
                anchor: Anchor = .center)

    public static let identity: Transform
}

public struct Animation<Value: Animatable>: Sendable {
    public let keyframes: [Keyframe<Value>]
    public let timing: TimingFunction

    public struct Keyframe<V: Animatable>: Sendable {
        public let time: CMTime
        public let value: V
        public static func at(_ seconds: TimeInterval, value: V) -> Keyframe<V>
        public static func at(_ time: CMTime, value: V) -> Keyframe<V>
    }

    public static func keyframes(_ keyframes: [Keyframe<Value>], timing: TimingFunction = .linear) -> Animation<Value>
}

public protocol Animatable: Sendable {
    /// Interpolate between two values at fraction `t` in 0...1. Engine drives this
    /// per-frame from the current composition time mapped through the timing function.
    static func interpolate(_ a: Self, _ b: Self, t: Double) -> Self
}
extension Transform: Animatable
extension Double: Animatable    // for opacity / filter intensity

public enum TimingFunction: Sendable {
    case linear, easeIn, easeOut, easeInOut
    case cubicBezier(_ p1: CGPoint, _ p2: CGPoint)
    case custom(@Sendable (Double) -> Double)
}

public extension VideoClip {
    func transform(_ transform: Transform) -> VideoClip
    func transform(_ base: Transform, animation: Animation<Transform>) -> VideoClip
    func opacity(_ opacity: Double) -> VideoClip
    func opacity(_ base: Double, animation: Animation<Double>) -> VideoClip
}
public extension ImageClip { /* same surface */ }
public extension TitleSequence { /* same surface */ }

public extension TextOverlay {
    func animation(_ animation: any TextAnimation) -> TextOverlay
}

public protocol TextAnimation: Sendable {
    /// Returns a CAAnimation tree (or layer-tree fragment) for the engine's
    /// CALayer-backed text render. Engine-internal — consumers use the public
    /// recipes below.
    func makeAnimations(in layer: CALayer, duration: CMTime) -> [CAAnimation]
}

public extension TextAnimation where Self == FadeByLetter {
    static func fadeByLetter(duration: CMTime) -> FadeByLetter
    static func fadeByLetter(duration: TimeInterval) -> FadeByLetter
}
// + SlideIn, ScaleUp, …

public extension AudioTrack {
    func crossfade(_ duration: CMTime) -> AudioTrack
    func crossfade(_ duration: TimeInterval) -> AudioTrack
}
```

**Tier breakdown**

- **Tier 0** *(this RFC)* — design doc only.
- **Tier 1** — Per-clip Transform. `Transform` value type + modifiers + engine wiring through `AVMutableVideoCompositionLayerInstruction.transform`. Static case only — no animations yet. ~250 LOC + tests.
- **Tier 2** — Keyframe system. `Animation<T>`, `Animatable`, `TimingFunction`, animated `transform(_:animation:)` and `opacity(_:animation:)` modifiers. Engine evaluates animations per-frame in `KadrVideoCompositor` and the simple-path layer instruction. ~400 LOC + tests.
- **Tier 3** — Animated `TextOverlay`. CALayer-backed render path for the export pipeline via `AVVideoCompositionCoreAnimationTool`. Built-in recipes (`fadeByLetter`, `slideIn`, `scaleUp`). ~350 LOC + tests.
- **Tier 4** — Audio cross-fades. `AudioTrack.crossfade(_:)` modifier + engine ramp generation in `buildBackgroundAudioMixParameters`. ~120 LOC + tests.
- **Tier 5** — Release prep: ROADMAP / CHANGELOG / README / V080Showcase / develop → main / tag.

**v0.8.x patches — staged after v0.8.0, before v0.9.0**

These are real user needs that don't have to ship in the headline cycle but should land before v0.9 starts. All additive, none breaking.

- **v0.8.1 — `Position` / `Size` as `Animatable`** + `.position(_:animation:)` / `.size(_:animation:)` modifiers on `ImageOverlay` / `StickerOverlay` / `Watermark`. The v0.8.0 `Animatable` protocol covers `Transform` and `Double`; extending it to coordinate types is a small, mechanical addition (interpolate is straightforward arithmetic) that unlocks animated image/sticker overlays — sliding watermarks, animated logo placements, drifting stickers.
- **v0.8.2 — Filter intensity animation.** `VideoClip.filter(_:animation:)` taking a single `Filter` + `Animation<Double>`. Engine composes the animated intensity scalar with the static filter at evaluation time. Real use cases: animated blur sweeps, gradual sepia fades, intensity-ramped vignette.
- **v0.8.3 — `AudioTrack.volumeRamp(start:end:during:)`.** Granular volume automation between two points. Sister API to `.fadeIn` / `.fadeOut` for arbitrary ramps mid-track.
- **v0.8.4 — More `Filter` presets.** `gaussianBlur`, `vignette`, `sharpen`, `zoomBlur`, `glow`. Closes the parity gap with IMG.LY (60+ filters) and VideoLab.

**Truly deferred — wishlist (may never ship)**

These were considered and intentionally left off the roadmap. They're additive — adding them later is non-breaking — but the user need is thin enough that we may never implement them. Captured here so future maintainers don't redo the analysis.

- **Per-segment timing functions** (different ease per keyframe segment) — global `TimingFunction` per `Animation<T>` plus `.custom((Double) -> Double)` covers ~95% of cases. The remaining 5% can write their own piecewise curve in the `.custom` closure. Likely never adds enough value to justify the API expansion.
- **Equal-power / S-curve audio cross-fades** — niche audio-engineering polish. Linear ramps in v0.8.0 are perceptually fine for most music swaps; pro-audio apps that care can build their own ramps via `.volumeRamp(...)`. Probably stays a nice-to-have forever.
- **`Animation<T>` on `Compositor` parameters** — custom compositors are stateless `Sendable`; animated compositor parameters (e.g., a chroma-key threshold that animates) belong on the calling site, not as a kadr-managed surface. Compositor authors handle their own animation state if they need it.
- **`CropRegion` keyframes** (composition-level animated crop) — clip-level `Transform` animation already covers the common Ken Burns use case (apply to an `ImageClip` or `VideoClip`). Composition-level animated crop is genuinely rare. Defer indefinitely.
- **Real-time DSP audio nodes** (reverb, EQ, compression on `AudioTrack`) — already explicit non-goal. AudioKit is the right answer for DSP-heavy audio work; kadr's audio surface stays declarative + `AVMutableAudioMix`-shaped.

**Engineering notes**

- **Animation eval cost.** `KadrVideoCompositor.process` is called per frame; computing interpolated values per frame is fine for tens of animatable properties but could matter for compositions with hundreds. Decision: cache the resolved keyframe segments at instruction-build time (one-time CPU work) so per-frame eval is one binary search + one `interpolate(_:_:t:)` call. Validated once we benchmark in v1.0.
- **Existing animation-free fast path stays.** Compositions without animations skip the per-frame eval entirely — the existing `AVMutableVideoCompositionLayerInstruction` static-transform path is faster and we keep it.
- **`AVVideoCompositionCoreAnimationTool` export-only constraint.** Already documented in the v0.4 architectural note. Animated text follows the same constraint — engine bakes it into the export, kadr-ui v0.6 will provide the preview surface via `AVSynchronizedLayer`.

**Migration**

Pure additive. Every v0.7 composition compiles unchanged. New surface is opt-in:
- No `.transform(_:)` call → no transform applied (engine sees `nil`)
- No `.animation` argument → static value, existing layer-instruction path
- No `TextOverlay.animation(_:)` → existing fast text render
- No `AudioTrack.crossfade(_:)` → existing audio behavior

## v0.9 design — Advanced timing

The pre-v1.0 timing cleanup. Three additions that finish kadr's timing story before semver lock: non-linear playback speed on `VideoClip`, pitch-preserving speed on `AudioTrack`, and caption authoring / ingest. All additive — every v0.8 composition compiles unchanged.

### Problem

Kadr 0.2 introduced `VideoClip.speed(_:)` as a flat multiplier — the whole clip plays at 0.5× or 2×. The signature CapCut feature is a *speed curve*: ease into slow-motion at a specific moment, hold, ease back to normal. v0.9 closes that.

`AudioTrack` has fade-in / fade-out / volume ramps / crossfade (v0.7 + v0.8.3) but no speed control. Pitch-preserving audio speed is a v0.7-deferred item that would feel awkward to add post-v1.0.

Captions are the missing piece for a complete "ready to share" video composition. AVFoundation supports embedding them as an `AVMetadataItem` group at export.

### Scope lock

In scope:
- **Speed curves** on `VideoClip` — `.speed(curve:)` accepting an `Animation<Double>` whose values are speed multipliers over clip-relative time. Engine integrates the curve into a piecewise-linear time map and applies via repeated `scaleTimeRange(_:toDuration:)` segments.
- **`AudioTrack.speed(_:)`** — pitch-preserving via `AVMutableCompositionTrack.scaleTimeRange` + `AVAudioMixInputParameters.audioTimePitchAlgorithm = .timeDomain` (good for music) or `.spectral` (good for voice). Default `.spectral` for voice-friendly; opt-in `.timeDomain`.
- **Caption surface in core** — `Caption` value type (text + timeRange), `Video.captions(_:)` modifier, engine bakes as `AVMetadataItem` group at export. The AVFoundation bridge only.
- Reuses `Animation<Double>` for speed curves — no new keyframe machinery.

Out of scope (moved to `kadr-captions` adapter or deferred):
- **SRT / VTT / iTT file parsers and writers** — moved to the `kadr-captions` adapter (its v0.1.0 scope). Parsing real-world caption files has more variance than it looks (UTF-8 BOM / Windows-1252 fallback, malformed timestamps, VTT cue settings, inline styles); that's a separate package's job, not core's. Reading and writing the same format are dual operations — splitting them across packages would be incoherent, so both directions live in the adapter.
- **Caption styling / positioning / animation** — adapter scope; maps onto v0.8 `TextOverlay` + `textAnimation`.
- **Speed curves on `AudioTrack`** — requires AVAudioEngine for non-linear pitch preservation; current AVAudioMix + `scaleTimeRange` is linear-only. Flat speed multiplier is the v0.9 deliverable; non-linear stays out.
- **Speed curves on `ImageClip` / `TitleSequence`** — these have synthetic timelines; "speed" doesn't apply. Use animation on the clip's `transform` / `opacity` if you want time-shaping.
- **`SpeedCurve` as its own value type** — speed curves are `Animation<Double>` semantically; introducing a parallel type would mean two animation systems. Reuse keeps the surface coherent.

### Captions decision: AVFoundation bridge in core, parsers in adapter (locked)

The roadmap left this open. Locking it: **`Caption` + `Video.captions(_:)` + engine writer in core; SRT / VTT / iTT parsers + writers in `kadr-captions`**. Reasoning:

- The `AVMetadataItem` writer (~100 LOC) is the only piece that genuinely belongs in core — it's the AVFoundation bridge, and AVFoundation is already a core dependency. Plus the `Caption` value type (~30 LOC) and `Video.captions(_:)` modifier (~20 LOC). Total core surface: ~150 LOC.
- File parsers (~400 LOC across SRT + VTT + iTT, plus their writers) don't earn the core slot. They have real-world variance (encodings, malformed-timestamp recovery, cue settings) that warrants its own package's release cadence and test surface.
- "Parsers in core, writers in adapter" would be incoherent — reading and writing the same format are dual operations. Both go in the adapter.
- Keeps core's binary-size and surface-area cost down for users who never touch captions.
- Adapter consumers do `import Kadr; import KadrCaptions; let caps = try Caption.load(srt: url); video.captions(caps)`. The parser produces core's `Caption` values; the modifier comes from core. Clean handoff.

### API examples

```swift
import Kadr

// 1. Speed curve — slow-mo dip then ease back to normal
VideoClip(url: clipURL)
    .trimmed(to: 0...4)
    .speed(curve: .keyframes([
        .at(0.0, value: 1.0),
        .at(1.5, value: 0.25),
        .at(2.5, value: 0.25),
        .at(4.0, value: 1.0),
    ], timing: .easeInOut))

// 2. Audio speed — pitch-preserving 1.25× narration
AudioTrack(url: vo)
    .speed(1.25)               // default .spectral, voice-friendly
    .speed(1.25, algorithm: .timeDomain)  // music-friendly opt-in

// 3. Captions — handcrafted in DSL
Video {
    VideoClip(url: clipURL)
}
.captions([
    Caption(text: "Hello world", timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))),
    Caption(text: "Welcome back", timeRange: CMTimeRange(start: CMTime(seconds: 2, preferredTimescale: 600), duration: CMTime(seconds: 3, preferredTimescale: 600))),
])

// 4. Captions — load from SRT (kadr-captions adapter)
import KadrCaptions  // separate package
let captions = try Caption.load(srt: srtURL)  // adapter extension on Caption
video.captions(captions)
```

### Public surface sketch

```swift
public extension VideoClip {
    /// Apply a speed curve — non-linear playback rate over clip-relative time. Values
    /// in the animation are speed multipliers (1.0 = normal, 0.5 = half-speed, 2.0 = 2×).
    /// Engine integrates the curve into a piecewise-linear time map. Composes with
    /// `trimmed(to:)`: trim is applied first (selects the source range), then the
    /// speed curve maps that range to the timeline.
    func speed(curve: Animation<Double>) -> VideoClip
}

public extension AudioTrack {
    /// Pitch-preserving speed multiplier. `1.0` = normal, `1.25` = 25% faster while
    /// keeping the original pitch. Default `algorithm` is `.spectral` (voice-friendly).
    /// Use `.timeDomain` for music-friendly time stretching at small ratios.
    func speed(_ multiplier: Double, algorithm: AudioTimePitchAlgorithm = .spectral) -> AudioTrack
}

public enum AudioTimePitchAlgorithm: Sendable {
    case spectral    // best for voice
    case timeDomain  // best for music at small ratios (0.75x – 1.5x)
    case varispeed   // no pitch correction (chipmunk effect)
}

public struct Caption: Sendable, Equatable {
    public let text: String
    public let timeRange: CMTimeRange
    public init(text: String, timeRange: CMTimeRange)
}

public extension Video {
    /// Attach a caption track. Engine bakes as an `AVMetadataItem` group with
    /// `.subtitle` identifier at export. Multiple calls accumulate (later wins on
    /// timing overlap).
    func captions(_ captions: [Caption]) -> Video
}

// SRT / VTT / iTT parsers and writers live in the `kadr-captions` adapter package,
// not in core. They produce / consume the `Caption` value type defined here.
```

### Engine notes

- **Speed curves.** Discretize the `Animation<Double>` into N piecewise-linear segments at a fixed sampling rate (suggest 30 Hz to match preview frame rate). For each segment compute source-range and target-duration, then call `AVMutableCompositionTrack.scaleTimeRange(_:toDuration:)` per segment. AVFoundation handles the per-segment time mapping; we trade resolution for AVFoundation's fast path. Higher-frequency sampling improves smoothness at the cost of more `scaleTimeRange` calls; benchmark in tier 1.
- **Speed curves and audio.** When a `VideoClip` carries a speed curve, the clip's audio (if not muted, no replacement audio) follows the same time map. We piggyback on the same per-segment scaleTimeRange. Pitch correction defaults to `.spectral` for parity with v0.9's `AudioTrack.speed`.
- **AudioTrack.speed.** Apply `scaleTimeRange(_:toDuration:)` on the audio composition track at insert time, set `audioTimePitchAlgorithm` on the corresponding `AVMutableAudioMixInputParameters`. Composes with all v0.7 / v0.8.3 audio surface (fades, ramps, ducking, crossfade) — those operate on the *target* duration after scaling.
- **Captions.** Build `[AVMetadataItem]` with key `commonKey: .commonKeyDescription` and key space `.common`, plus `time`/`duration` set per caption. Attach to the export's `metadata` array. Compatible with QuickTime / iOS Photos but does not produce a styled subtitle track; for real subtitle tracks (visible in YouTube / Final Cut), the post-v1.0 `kadr-captions` adapter will offer an `AVAssetWriter`-based path.

### Tier breakdown

Mirrors the established RFC-then-tiers staging.

- **Tier 0** *(this PR)* — design doc only. Locks the surface and the captions decision. No code.
- **Tier 1** — `VideoClip.speed(curve:)`. The biggest tier — engine work for piecewise scaleTimeRange + per-segment audio handling. ~500 LOC + tests. Ships as **v0.9.0**.
- **Tier 2** — `AudioTrack.speed(_:)`. Surface + engine wiring. ~150 LOC + tests. Ships as **v0.9.1**.
- **Tier 3** — `Caption` type + `Video.captions(_:)` modifier + engine `AVMetadataItem` writer. The AVFoundation bridge only. ~150 LOC + tests. Ships as **v0.9.2**.

SRT / VTT / iTT parsers and writers — formerly Tier 4 — moved out of the v0.9 cycle to `kadr-captions` v0.1.0. Each in-cycle tier still ships as its own minor; no big-bang.

### Test strategy

- **Speed curves.** Pure helpers: `discretizedSegments(curve:duration:rate:)` (returns `[(sourceRange, targetDuration)]`), `integratedDuration(curve:over:)`. Engine smoke tests: a clip + speed curve exports without error, output duration matches integrated curve. Comparison test: linear curve `.keyframes([(0,1),(d,1)])` produces identical output to no curve at all.
- **AudioTrack.speed.** Pure: rounding behavior at `1.0`, integer-multiple ratios. Engine smoke test: track inserts with the correct pitch algorithm.
- **Caption metadata writer.** Engine test: an exported video with `.captions([...])` has a non-empty metadata array with the expected count, items have the correct time/duration. `Caption` value-type equality.

Target coverage: ~35 new tests across the cycle. Suite floor: 320 → 355. (Down from earlier 380 estimate after parsers moved to `kadr-captions`.)

### Compatibility

- **Pure additive.** Every v0.8 composition compiles unchanged.
- **Bumps minimum.** None — same platform floor as v0.8 (iOS 16+ / macOS 13+ / tvOS 16+ / visionOS 1+, Swift 6.0).
- **kadr-ui.** v0.9 surface is engine-side; kadr-ui doesn't need to change to consume it. Speed-curve UI and caption editor land in kadr-ui v0.7 (consuming v0.9), tracked in the kadr-ui roadmap.

### Migration

None required. New surface is opt-in:
- No `.speed(curve:)` call → existing flat `speed(_:)` (or no speed at all) keeps working.
- No `AudioTrack.speed(_:)` → existing audio behavior.
- No `.captions(_:)` → no metadata embedded.

### Open questions (track in PRs, not blocking RFC merge)

- **Speed-curve sampling rate.** 30 Hz is the obvious starting point (matches preview); benchmark whether 60 Hz produces visibly smoother slow-mo at the cost of 2× scaleTimeRange calls. Decision in tier 1.
- **Speed-curve serialization.** Should a speed curve survive a `Video` round-trip through some future serialization format? Tracked under v1.0 stability work; deferred from v0.9.

## v0.10.0 design — Pre-v1.0 polish

Three small additions before semver lock. None expand the public surface meaningfully — they close gaps that real consumers (kadr-reels-studio's ProjectStore, kadr-ui's InspectorPanel) hit while building against the v0.9.x surface. Pure additive.

### Problem

Three concrete pain points the v0.9.x cycle didn't address:

1. **`Filter.withScalar(_:)` is internal.** kadr-ui's `InspectorPanel` emits a new scalar value through its `onFilterIntensity` callback, expecting the consumer to rebuild the filter. But the helper that does exactly that — `Filter.withScalar(_:)` — is internal to kadr. kadr-reels-studio's ProjectStore had to duplicate the entire 11-case switch to apply intensity edits. Any other consumer building an inspector hits the same wall.
2. **No solid-color clip primitive.** Both kadr-reels-studio's `SampleProject` and kadr-ui's `Examples/SimpleViewer` render a `PlatformImage` of solid color, then wrap in `ImageClip(_:duration:)`. ~30 LOC of boilerplate per use site, plus full-resolution memory for what's effectively a single pixel.
3. **No per-track opacity.** `Track {}` carries clip-level opacity per clip, but the track itself can't fade as a unit. Common edit ("fade B-roll over A-roll") requires manually applying the same opacity to every clip in the track.

### Scope lock

In scope:
- **`Filter.withScalar(_:)` made public** — the existing helper. No behavior change. Callers (`InspectorPanel` consumers, custom keyframe builders) can now reuse rather than duplicate.
- **`ImageClip.color(_:duration:)` static factory** — produces an `ImageClip` backed by a 1×1 solid-color `PlatformImage`. AVFoundation stretches the 1-pixel source over the render canvas; for solid color the stretch is artifact-free. Two overloads (`CMTime` and `TimeInterval = 3.0`).
- **`Track.opacity(_:)` modifier** — per-track opacity in `0...1`. Engine multiplies any per-clip opacity by `track.opacity` at layer-instruction-build time, so a track with `.opacity(0.5)` containing a clip at `.opacity(0.8)` renders that clip at effective opacity `0.4`. Inner-Track recursive pre-render path applies the same multiplier.

Out of scope:
- **`ColorClip` as a distinct type** — considered, dropped. The factory approach gives identical UX without expanding the type surface; pattern-matching by clip type rarely matters for solid backgrounds.
- **Gradient / animated color clips** — out of scope; the factory's 1×1 source can't animate. A v0.10.x patch could add a higher-res renderer if demand emerges.
- **Track-level Transform** — out of scope for v0.10; would expand `Track` substantially. Per-clip Transform inside a Track already covers the common cases.
- **Track-level animation (`opacityAnimation` / `transformAnimation`)** — out of scope; clip-level animation handles fade-in/fade-out workflows already.

### API examples

```swift
import Kadr
import AVFoundation

// 1. Filter.withScalar — public now
let f = Filter.brightness(0.2)
let f2 = f.withScalar(0.5)
// Equivalent to Filter.brightness(0.5); useful when you have a Filter value and
// only want to substitute its scalar (e.g. driving a slider).

// 2. ImageClip.color — solid-color clip
Video {
    ImageClip.color(.red, duration: 2.0)            // TimeInterval form
    ImageClip.color(.blue, duration: cmt(1.5))      // CMTime form
}

// 3. Track.opacity — per-track fade
Video {
    VideoClip(url: aroll).trimmed(to: 0...10)       // base track
    Track {
        VideoClip(url: broll1).trimmed(to: 0...3)
        VideoClip(url: broll2).trimmed(to: 0...4)
    }
    .opacity(0.6)                                   // entire B-roll track at 60%
    .at(time: 2.0)
}
```

### Public surface sketch

```swift
public extension Filter {
    /// Build a new filter case substituting `scalar` for this filter's primary
    /// numeric parameter. Filters without a scalar (.mono, .lut, .chromaKey)
    /// return `self` unchanged. Made public in v0.10 — kadr-ui's InspectorPanel
    /// emits new scalar values that consumers apply via this helper.
    func withScalar(_ scalar: Double) -> Filter
}

public extension ImageClip {
    /// Build an `ImageClip` of solid color. Memory-efficient (1×1 source image
    /// stretched by AVFoundation's aspect-fill), artifact-free on stretch because
    /// every pixel is identical.
    static func color(_ color: PlatformColor, duration: CMTime) -> ImageClip
    static func color(_ color: PlatformColor, duration: TimeInterval = 3.0) -> ImageClip
}

public extension Track {
    /// Multiply every clip's effective opacity by `factor` at layer-instruction-
    /// build time. `factor` in `0...1`; default `1.0` (no fade).
    func opacity(_ factor: Double) -> Track
}
```

### Engine notes

- **`Filter.withScalar`** — pure visibility change. No engine code touched.
- **`ImageClip.color`** — synthesizes a 1×1 `PlatformImage` once at construction (`UIGraphicsImageRenderer` on iOS, `NSImage(size:1×1)` on macOS), wraps in the existing `ImageClip(_:duration:)` init. Engine treats it identically to any other `ImageClip`; AVFoundation stretches the 1-pixel source via aspect-fill.
- **`Track.opacity`** — adds an `opacityFactor: Double` field on `Track` (default `1.0`). When the engine builds layer instructions for clips inside a `Track`, the per-clip `opacity` (defaulting to `1.0`) gets multiplied by the parent track's `opacityFactor`. The recursive pre-render path (Tracks-with-transitions, Tracks-with-nested-Tracks) applies the same multiplier on the inserted-pre-rendered-track's instruction.

### Tier breakdown

- **Tier 0** *(this PR)* — design doc only. No code.
- **Tier 1** — `Filter.withScalar` public + `ImageClip.color` factory. ~30 LOC + tests.
- **Tier 2** — `Track.opacity` modifier + engine wiring. ~100 LOC + tests.
- **Tier 3** — Release prep + ship as **v0.10.0**.

### Test strategy

- **`Filter.withScalar`** — already tested internally; expose a couple of public-surface compile-time signature checks.
- **`ImageClip.color`** — confirms duration / image are wired (1×1 source).
- **`Track.opacity`** — pure helper for the multiplier (unit-tested without engine), plus engine smoke test that exports a Video with `Track.opacity(0.5)` and asserts the AVMutableVideoCompositionLayerInstruction's recorded opacity ramps reflect the multiplier.

Target test count for v0.10: ~15 new tests. Suite: 506 → ~521.

### Compatibility

- Pure additive — every v0.9.x composition compiles unchanged.
- No platform-floor change.
- Bumps kadr-ui's recommended dep floor in a follow-up patch (kadr-ui can drop the duplicated `withScalar` shim once v0.10 ships); same for kadr-reels-studio.

### Open questions (track in PRs, not blocking RFC merge)

- **`Track` opacity vs `opacity` naming.** Short name conflicts with potential future per-track Transform's opacity field. v0.10 uses `.opacity(_:)` for the modifier and `opacityFactor` for the stored field, mirroring the Clip protocol's split. Revisit if a Transform.opacity ever lands.
- **`ImageClip.color` on macOS via NSImage.** Solid-color `NSImage` synthesis differs slightly from `UIImage`; tests on both paths.

---

## v0.10.1 — Animation-clearing modifiers

**Status:** RFC. No code yet.

### Motivation

kadr's animation-bearing properties (`Clip.transform` / `transformAnimation`, `Clip.opacity` / `opacityAnimation`, `VideoClip.filters` / `filterAnimations`) ship setter modifiers that *install* an animation but no public path to *clear* one:

```swift
// kadr v0.10 surface — installation only
clip.transform(t)                            // sets static, preserves any existing animation
clip.transform(t, animation: a)              // sets static + animation
                                             // (no signature for "clear the animation, keep the static")
```

This asymmetry forces every consumer building a keyframe-authoring UI (the canonical case: `kadr-reels-studio`) to bypass the modifier surface and reconstruct the clip from `init(...)`, manually re-applying every property:

```swift
// reels-studio v0.3 Tier 1 — ProjectStore+Keyframes.swift, ~120 LOC
nonisolated static func rebuildVideoClip(
    _ source: VideoClip,
    transform: Transform?, transformAnimation: Animation<Transform>?,
    opacity: Double?, opacityAnimation: Animation<Double>?
) -> VideoClip {
    var rebuilt = VideoClip(url: source.url)
    if let trim = source.trimRange { rebuilt = rebuilt.trimmed(to: trim) }
    if source.isReversed { rebuilt = rebuilt.reversed() }
    if source.isMuted { rebuilt = rebuilt.muted() }
    if let curve = source.speedCurve { rebuilt = rebuilt.speed(curve: curve) }
    else if source.speedRate != 1.0 { rebuilt = rebuilt.speed(source.speedRate) }
    for (i, filter) in source.filters.enumerated() { … }
    // ... and so on
}
```

The maintenance footgun: every kadr release that adds a `Clip` field (more animatable properties, future modifiers like `.colorGrade`, etc.) means every editor consumer's rebuild helper silently loses that field unless updated in lock-step. Same shape as the silent-data-loss audit caught in reels-studio v0.2 Tier 1.5 (`TextStyle.color`, `VideoClip.filters`, `Transform` all dropping in the persistence bridge for the same reason).

This is defensive plumbing every editor consumer needs — it should live in kadr core, not get re-invented downstream.

### Public API

Add three setter modifiers per animatable-property type, surfaced on every `Clip` conformer that exposes the property:

```swift
extension VideoClip {
    /// Replace the transform animation, preserving the static base
    /// transform. Pass `nil` to clear the animation; the engine then
    /// renders the static value at every frame.
    public func transformAnimation(_ animation: Animation<Transform>?) -> VideoClip

    /// Replace the opacity animation. Pass `nil` to clear.
    public func opacityAnimation(_ animation: Animation<Double>?) -> VideoClip

    /// Replace the animation on `filters[index]`. Pass `nil` to clear.
    /// No-op if `index` is out of range.
    public func filterAnimation(at index: Int, _ animation: Animation<Double>?) -> VideoClip
}

extension ImageClip {
    public func transformAnimation(_ animation: Animation<Transform>?) -> ImageClip
    public func opacityAnimation(_ animation: Animation<Double>?) -> ImageClip
}

extension TitleSequence {
    public func transformAnimation(_ animation: Animation<Transform>?) -> TitleSequence
    public func opacityAnimation(_ animation: Animation<Double>?) -> TitleSequence
}
```

**Naming.** `transformAnimation(_:)` mirrors the storage property name. The modifier signature differs from the existing `transform(_:animation:)` (which sets both) so there's no overload collision. Consumers wanting "set both" keep using `.transform(_:animation:)`; consumers wanting "set just the animation" reach for `.transformAnimation(_:)`.

**Semantics.**
- Static base property unchanged.
- Animation field assigned to the new value.
- Clip identity (`clipID`, `startTime`) preserved.
- All other fields preserved.

### Tier breakdown

- **Tier 0** *(this PR)* — RFC. No code.
- **Tier 1** — Implement the seven modifiers (3 on VideoClip, 2 each on ImageClip / TitleSequence). ~80 LOC + 15 tests. Each test verifies: the target animation field updates correctly; nil clears it; no other field is disturbed; clip identity survives.
- **Tier 2** — Release prep + ship as **v0.10.1**.

### Test strategy

Per-modifier:
- **Set non-nil:** assert the animation field is the passed value.
- **Set nil:** assert the animation field is `nil` even when one was previously installed.
- **Field isolation:** start with a clip carrying every other field set (`trimRange`, `isReversed`, `isMuted`, `speedRate`, `speedCurve`, `filters`, `transform`, `opacity`, `clipID`, `startTime`); after applying the modifier, every other field equals its pre-call value.
- **Filter index out-of-range:** `filterAnimation(at: 99, _:)` returns the clip unchanged.

Target: ~15 new tests. Suite floor unchanged otherwise.

### Compatibility

- **Pure additive.** Every v0.10.0 composition compiles unchanged. No existing modifier signature is touched.
- **No semver-major bump.** Patch release v0.10.1 — additive setter modifiers are the textbook safe surface change.
- **Recommended consumer follow-up.** Once v0.10.1 is out, `kadr-reels-studio`'s `ProjectStore+Keyframes.swift` can drop the five `rebuildVideoClip` / `rebuildImageClip` / `rebuildTitleSequence` helpers (~120 LOC) and use the new modifiers directly. Same for any other consumer that's hitting the same pattern.

### Open questions (track in PRs, not blocking RFC merge)

- **Should `filterAnimation(at:_:)` raise on out-of-range index?** RFC says no-op for parity with kadr's existing tolerance for invalid input (e.g. `Filter.withScalar` on a non-scalar filter). Could go either way — surface a `KadrError.filterIndexOutOfRange` instead. Lean: silent no-op matches the editor-consumer mental model.
- **Position / Size animations on overlays.** kadr-ui v0.7 added `Overlay.positionAnimation` / `sizeAnimation` (on `ImageOverlay` / `StickerOverlay`). Should v0.10.1 ship matching `positionAnimation(_:)` / `sizeAnimation(_:)` clearers on the overlay types? Yes, in scope — same pattern, ~40 more LOC.
- **`AudioTrack.volumeAnimation`?** Not a thing today — kadr's `AudioTrack.volumeRamps` is array-based, not `Animation<Double>`. Leave alone unless a future tier unifies the surface.

## v0.11.0 — API hardening + correctness

**Status:** RFC. No code yet.

### Motivation

A cross-package audit before the v1.0 stability commitment surfaced three load-bearing correctness gaps in the public DSL that should be fixed *before* the API freezes — once v1.0 ships, each becomes a breaking change with no clean migration window.

The cycle is intentionally breaking; the v0.10.x patch ladder isn't the right home. Bundle in one cycle so consumers (kadr-ui v0.10.0, reels-studio v0.6.0) bump together.

### Scope lock — v0.11

In scope:
- **`CancellationToken` data-race fix.** Today: `_isCancelled: Bool` + `exportSession: AVAssetExportSession?` are non-atomic fields under `@unchecked Sendable`. `register()` (export background) and `cancel()` (UI) race; the `@unchecked` suppresses the compiler check without making it safe. Fix via `OSAllocatedUnfairLock` or actor isolation.
- **`VideoClip.speed` type-level exclusivity.** Today: `speed(_:)` and `speed(curve:)` mutually clear each other through a documented side-effect. Collapse to a single `Speed` enum: `.flat(Double)` / `.curved(Animation<Double>)`. Compile-time exclusivity. Migration: keep deprecated overloads for one minor.
- **`filterAnimations` keyed by stable filter ref, not parallel-array index.** Today: `filters: [Filter]` + `filterAnimations: [Animation<Double>?]` coupled by array index. Reordering one without rotating the other silently re-maps animations to the wrong filters. `ProjectDocument` v3 persistence shifts indices on filter deletion — a real bug waiting to fire. Introduce `FilterID` (UUID-backed) on each `Filter` case and key animations by id.
- **Stale comment sweep.** `Video.swift` multi-input compositor / `ImageClip.at(time:)` notes still reference "engine wiring lands in the multi-track engine PR" (shipped v0.6). Sweep.

Out of scope:
- Engine perf (CIImage pooling, duration caching) — v0.12.
- HDR / Dolby Vision pipeline — v0.13.
- Zero-duration / NaN-time defensive checks — track separately if QA flags.

### Public API changes

```swift
// MARK: - Tier 1: CancellationToken atomicity

// No public API change — internal field protection only. Callers see the
// same `register(...)` / `cancel()` surface; race-free under strict
// concurrency. `@unchecked Sendable` removed.

// MARK: - Tier 2: VideoClip.speed enum

public enum Speed: Sendable, Equatable {
    case flat(Double)
    case curved(Animation<Double>)
}

extension VideoClip {
    /// Replaces the old `speed(_:)` / `speed(curve:)` pair. Single setter,
    /// single getter. Deprecated `speed(_:)` / `speed(curve:)` overloads
    /// kept for one minor.
    public func speed(_ value: Speed) -> VideoClip
    public var speed: Speed { get }
}
```

```swift
// MARK: - Tier 3: Filter keyed by FilterID

public struct FilterID: Hashable, Sendable {
    public init(_ rawValue: String)  // matches ClipID / LayerID
}

extension Filter {
    /// Stable identity assigned at construction. Survives reorder, copy,
    /// and Codable round-trip. Animations bind to the id, not the array
    /// position.
    public var id: FilterID { get }
}

extension VideoClip {
    /// Animations are now a dictionary keyed by `FilterID`. The old
    /// parallel-array API stays for one minor (deprecated) and migrates
    /// on construction.
    public func filterAnimation(for id: FilterID, _ animation: Animation<Double>?) -> VideoClip
    public func filterAnimation(for id: FilterID) -> Animation<Double>?
}
```

### Migration

- **`speed`:** kept compat overloads emit a `Speed` case; deprecated for one minor; removed in v0.12.
- **`filterAnimations`:** the v0.10.1 `filterAnimation(at index: Int, _:)` clearer stays as a deprecated overload that resolves index → `FilterID` lazily. Consumer code (reels-studio v0.6 floor bump) flips to the keyed API. Removed in v0.12.
- **Codable shape:** `ProjectDocument`-style mirrors (reels-studio v3 schema) need a v4 bump that adds `filterID: String?` per filter; absent on v3 → assigned a deterministic id derived from `(clipID, arrayIndex)` so old projects load cleanly.
- **`CancellationToken`:** internal, no consumer changes.

### Tier breakdown

- **Tier 0** *(this PR)* — RFC. No code.
- **Tier 1** — `CancellationToken` atomicity. `OSAllocatedUnfairLock` around `_isCancelled` + `exportSession`; cancel-during-register race tests. ~50 LOC + ~6 tests.
- **Tier 2** — `Speed` enum collapse. `Speed` type; `VideoClip.speed(_ value: Speed)` setter; deprecated overloads; `SpeedSampler` updates if needed; ~80 LOC + ~10 tests.
- **Tier 3** — `FilterID` + keyed animations. `FilterID` struct; per-`Filter`-case `id` assignment; `filterAnimations: [FilterID: Animation<Double>?]` internal storage; new keyed surface; index-based deprecated overloads; ~150 LOC + ~15 tests (including ordering + Codable round-trip).
- **Tier 4** — Stale-comment sweep + release prep + tag v0.11.0.

### Test strategy

- **`CancellationToken`:** stress test 1000 concurrent `cancel()` / `register()` interleavings; assert `isCancelled` and `exportSession` reach consistent state.
- **`Speed`:** flat → curved → flat round-trip; Codable round-trip preserves case; deprecated overloads emit the right `Speed` case.
- **`FilterID`:** reorder filters → animation still attached to original filter; delete filter → animation cleared; Codable round-trip preserves `FilterID`; old-style index-based overloads resolve to the right `FilterID`.

Target: ~30 new tests. Suite: 536 → ~566.

### Compatibility

- **Breaking** for `VideoClip.speed` getter (now returns `Speed` enum, not `Double`).
- **Additive** for setters; deprecated overloads for one minor.
- **Codable schema bump** — kadr's own export shape doesn't change, but downstream `ProjectDocument` mirrors need a v3 → v4 bump (handled in reels-studio v0.6 Tier 2).
- **Kadr-ui floor** stays at ≥ 0.10.0 — no kadr-ui surface uses the changed types directly. But kadr-ui v0.10.0 bumps its kadr floor to 0.11 for cleanliness.

### Open questions

- **Should `Filter.withScalar(_:)` rebuild preserve `FilterID`?** RFC says yes — the scalar value is a property of the filter case, not its identity. Reordering or rebuilding doesn't issue a new id. Tested.
- **Should the deprecated `speed(_:)` overload accept `0` (= pause)?** Existing API does; keep the same semantics in the `.flat(0)` case so behavior doesn't shift mid-migration.
- **`@unchecked Sendable` audit on the rest of the package** — only `CancellationToken` was flagged, but worth a sweep. Track separately as a v0.11.x patch if more surface.

## v0.12.0 — Text effects (stroke + shadow)

**Status:** RFC. No code yet.

### Motivation

`TextStyle` today carries `fontName / fontSize / color / alignment / weight` — enough to render readable copy, not enough to render readable copy *on a busy video frame*. Every CapCut / iMovie / Reels editor reaches for stroke or shadow within the first minute when their white text disappears against a bright background. Reels Studio v0.7 Tier 3 needs both surfaces; this cycle adds them.

Pairs with **reels-studio v0.7** which wires both into `OverlayInspectorArea` once we ship.

### Scope lock — v0.12

In scope:
- **`TextStyle.stroke: TextStroke?`** — `TextStroke(width: Double, color: PlatformColor)`. `nil` = no stroke (today's default). Renderer paints stroke *under* the fill.
- **`TextStyle.shadow: TextShadow?`** — `TextShadow(offset: CGSize, blur: Double, color: PlatformColor)`. `nil` = no shadow. Renderer paints shadow *behind* the text glyph layer.
- **Compositor wiring** in the text-overlay render path (both static `TextOverlay` and `TitleSequence`). On UIKit/AppKit this goes through `NSAttributedString` attributes (`.strokeWidth` + `.strokeColor`) for the stroke and a sublayer / `CGContext.setShadow(...)` for the shadow.
- **Static-only.** No animation on either field this cycle — both apply at render time and don't tween. Animated stroke / shadow lands when (if) a use case appears.

Out of scope:
- **Outline rendering** (positive `strokeWidth` only paints the stroke + fill; a *negative* width in `NSAttributedString` semantics would paint the stroke only). Defer — most consumers want the filled+stroked combo.
- **Gradient stroke / shadow.** Single colors only.
- **Glow** (multi-pass shadow). v0.13 candidate.
- **Animated stroke width** — not a v0.12 surface. The kadr animation system handles `Double` paths today; adding `Animation<TextStroke>` is a v1.0+ ergonomic.

### Surface

```swift
public struct TextStroke: Sendable, Equatable {
    public var width: Double          // points, render-space (0 = no stroke)
    public var color: PlatformColor

    public init(width: Double, color: PlatformColor = .black) {
        self.width = width
        self.color = color
    }
}

public struct TextShadow: Sendable, Equatable {
    public var offset: CGSize         // points, render-space
    public var blur: Double           // points
    public var color: PlatformColor

    public init(
        offset: CGSize = CGSize(width: 0, height: 2),
        blur: Double = 4,
        color: PlatformColor = .black
    ) {
        self.offset = offset
        self.blur = blur
        self.color = color
    }
}

public struct TextStyle: Sendable, Equatable {
    public var fontName: String?
    public var fontSize: Double
    public var color: PlatformColor
    public var alignment: Alignment
    public var weight: Weight
    public var stroke: TextStroke?            // NEW
    public var shadow: TextShadow?            // NEW
    // ...
}
```

`Equatable` excludes `PlatformColor` components today (AppKit's `NSColor` isn't `Equatable`). The new fields follow the same convention: stroke/shadow widths + offsets compare; colors are excluded from the compiler-synthesized equality. Tests pin this so a future "real `Color` equality" change doesn't silently flip semantics.

### Tier breakdown

#### Tier 1 — Surface + structs (no rendering)

- Add `TextStroke` + `TextShadow` Sendable structs.
- Add fields to `TextStyle` (default nil, additive).
- Update the existing `TextStyle.==` operator to compare new fields (excluding color components per the established convention).

~80 LOC + ~10 tests covering init defaults, mutation, equality.

#### Tier 2 — Renderer wiring

- UIKit / AppKit text-overlay compositor (live in `Sources/Kadr/Engine/Compositor/Text*.swift` — exact filename TBD at implementation time, the surface is one helper that builds an `NSAttributedString` + a `CGContext.setShadow` call).
- Stroke: `NSAttributedString.Key.strokeWidth` + `.strokeColor` (positive width = stroke + fill, matches the convention every other iOS text editor uses).
- Shadow: paint to `CGContext` with `setShadow(offset:blur:color:)` *before* the text draw call.
- Verify against export: a rendered frame with stroke + shadow should match the editor's preview.

~150 LOC + ~12 tests (snapshot-ish coverage at the unit level; full visual regression lands when kadr-ui exposes a `TextOverlayPreview` we can pixel-compare against — out of scope here).

#### Tier 3 — Stale-comment sweep + release prep + tag v0.12.0

- Walk `TextStyle.swift` + the compositor + every public docstring touching text rendering. Update example snippets so the new fields appear in the canonical "build a styled title" example.
- CHANGELOG entry. README mentions the new fields under "Text rendering."
- Tag, release, back-merge.

### Risks

- **Render parity.** AppKit's `NSAttributedString` stroke / shadow semantics drift slightly from UIKit's at sub-pixel widths. Pin the unit tests to integer widths and a single platform; cross-platform parity test is a v0.13 ergonomics item.
- **Schema bleed.** Consumers persisting `TextStyle` (reels-studio) need a schema bump downstream — flagged in the reels-studio v0.7 RFC as Schema v5. Coordinate the timing so old kadr + new reels-studio + old reels-studio doc combinations don't surprise anyone.

## v0.13.0 — Engine perf

**Status:** RFC. No code yet.

### Motivation

This is the final OSS-core cycle before the v1.0 semver lock, so it's deliberately a *pure-performance* cycle: **no new public surface, no behavior change.** Every composition that compiles against v0.12 compiles against v0.13 unchanged and renders identical bytes — it just allocates less and bakes faster. The intent is to walk into the v1.0 API freeze with the hot paths already tuned, so v1.0 is purely a stability guarantee and not a "we'll optimize later" promise.

The work is finally tractable because **reels-studio v0.7** gave us real consumer compositions with enough timeline complexity (multi-track + overlays + filters) to profile meaningfully. The three targets below are the top internal allocation hotspots those traces surfaced.

### Scope lock — v0.13

In scope (three pure-internal optimizations):

1. **Render hot-path — `KadrVideoCompositor` color-space hoist.** `process(request:)` calls `CGColorSpaceCreateDeviceRGB()` on **every composited frame** (`KadrVideoCompositor.swift:125`) before `ciContext.render(...)`. A 30 s 30 fps export allocates ~900 throwaway color-space objects for a value that never changes. Hoist it to a stored `let` alongside the already-shared `ciContext`. (Note: the RFC's original "CIImage pooling" framing was imprecise — `CIContext` is already shared since v0.5; the actual per-frame allocation is the color space. `CIImage(cvPixelBuffer:)` wrappers are cheap and value-semantic; pooling them buys nothing.)

2. **Render hot-path — `OverlayRenderer` build coalescing.** `buildLayerTree(...)` runs **once per export** (it builds the `CALayer` tree that `AVVideoCompositionCoreAnimationTool` then animates — not a per-frame path, despite the roadmap's "per-frame" wording). The win is build-time, not frame-time: coalesce repeated `cgImage(from:)` conversions and font/attribute construction across overlays that share an image source or `TextStyle`, so an N-overlay composition stops doing N redundant `CGImage` bridgings. Lower-yield than (1) and (3); kept because it's cheap and removes an O(N) build cost for overlay-heavy projects.

3. **Model — `Video.duration` compute-once.** `duration` (`Video.swift:264`) re-walks the entire `clips` array via `reduce` on **every** access, and consumers (timeline UIs, the exporter, progress estimation) read it repeatedly. Because `Video` is an immutable value type (`let clips`), duration is fully determined at construction — compute it once in the designated initializer and store it as a `let`. No `lazy var` (that would force `mutating` access and quietly break value semantics / `Sendable`).

Out of scope:

- **#4 — `AVAssetImageGenerator` / thumbnail reuse (deferred).** The roadmap's fourth target (a reusable scrub-path generator) requires a *stateful handle* — `thumbnail(at:)` today re-runs `PlaybackComposer.compose` **and** builds a fresh `AVAssetImageGenerator` on every call (`Video.swift:390–391`), and reusing either across scrub calls means holding state somewhere. That can't be done without adding public surface, which violates this cycle's headline promise. **Deferred to a v0.13.x patch or v1.0**, where a small additive `ThumbnailGenerator` type can be designed deliberately rather than smuggled into a perf cycle. reels-studio continues holding its own `AVAssetImageGenerator` in the meantime — no regression.
- **Any signature, default, or rendering change.** If a change would alter output bytes or a public type, it's out of scope by definition.
- **Threading / concurrency model changes.** The render-queue architecture stays as-is.

### Success criteria

- **Identical output.** Existing snapshot / frame-hash tests pass unchanged — this is the load-bearing guarantee of a no-behavior-change cycle.
- **Measured improvement.** Each fix lands with an `XCTest` `measure {}` benchmark demonstrating the reduction (fewer allocations / lower wall-clock on a representative composition). Target: **10–30 % export wall-clock** on overlay+filter compositions, dominated by (1). Benchmarks are evidence, not gates — they accompany each fix rather than forming their own leading tier.
- **No new public symbols.** A diff of the public API surface against v0.12 is empty.

### Tier breakdown *(grouped by subsystem)*

#### Tier 1 — Render hot-path (compositor + overlay)

- `KadrVideoCompositor`: hoist `CGColorSpaceCreateDeviceRGB()` to a stored `let colorSpace` (target #1).
- `OverlayRenderer`: coalesce redundant `cgImage(from:)` / attribute builds across overlays sharing an image source or `TextStyle` (target #2).
- Add a `measure {}` benchmark for a multi-track + overlay + filter export establishing the baseline these two fixes move.

~40 LOC + ~3 benchmark/regression tests. Highest-yield tier.

#### Tier 2 — Model (`Video.duration`)

- Compute `duration` once in the designated initializer; store as `let duration`. Route every secondary initializer / `with`-style copy through it so the value is computed exactly once per `Video` construction.
- Confirm `Sendable` / value semantics unaffected; pin a test that duration after every builder method (`.overlay`, `.backgroundMusic`, `.track`, crop) equals the old `reduce` result.

~15 LOC + ~4 tests. Pure internal; zero surface delta.

#### Tier 3 — Release prep + tag v0.13.0

- CHANGELOG entry (under a "Performance" heading — first cycle with no Added/Changed public entries; note explicitly "no API changes").
- ROADMAP: mark v0.13 shipped; note #4 deferred.
- README status block refresh; DocC index touch-up.
- Stale-comment sweep across the three touched files.
- Tag, GH release, develop→main back-merge per the standard flow.

### Risks

- **"Perf with no proof" trap.** A perf cycle with no measured delta is just churn. Mitigation: every tier carries a benchmark; if a fix doesn't move its benchmark, it doesn't ship. The color-space hoist (#1) is the one with a near-certain, explainable win (900 fewer allocations on a 30 s export); #2 is kept honest about being marginal.
- **Silent behavior drift.** The whole cycle's value rests on byte-identical output. Mitigation: rely on the existing frame-hash / snapshot suite as the gate; do not touch any code path that feeds pixels differently. The color-space object is reconstructed identically each frame today, so hoisting it is provably output-neutral.
- **`duration` semantics on degenerate clips.** `VideoClip` contributes `CMTime.zero` until metadata loads (documented). Computing once at init must preserve that exact quirk — the stored value is "sum of clip durations *at construction time*," identical to today's lazy `reduce`. Pin it in a test so a future "load metadata eagerly" change doesn't silently alter the contract.
- **Scope creep toward #4.** The thumbnail path is a real consumer pain point and the temptation to "just add a tiny generator handle" is exactly how a no-surface cycle grows surface. Held firmly out of scope; revisited deliberately in v0.13.x / v1.0.

## v0.14.0 — Core closeout (final pre-v1.0 cycle)

**Status:** RFC. No code yet.

### Motivation

This is the last cycle before the v1.0 semver lock, and its job is to leave kadr core with **nothing deferred**: ship the one additive surface that was punted from v0.13 (reusable thumbnail generation) and **remove every overdue deprecation** so v1.0 can be a *pure* lock — a stability guarantee with zero code changes, no API deletions in the same breath as "stable forever."

Two unrelated workstreams, bundled because together they close the core:

1. **Add `ThumbnailGenerator`** — the v0.13 RFC deferred this (it needs a stateful handle = new public surface, incompatible with v0.13's no-surface promise). It's the right shape for a scrubber / filmstrip: compose once, reuse one `AVAssetImageGenerator` across many frame requests.
2. **Remove three overdue deprecations** — all three are tagged *"Removal target: v0.12"* in source and were never removed. They've carried their replacements for three+ minors; the v1.0 freeze is the deadline.

### Why a *minor* (0.14.0), not a patch (0.13.1)

Removing public API is a breaking change. Under pre-1.0 semver a **minor** bump is the correct vehicle for breaking changes; a patch is not. The thumbnail generator is additive (would be a minor on its own anyway), so both fit cleanly in 0.14.0. After this, **v1.0.0 carries no code delta** — only the API-stability commitment, DocC tutorials, benchmarks, and the migration guide.

### Tier 1 — `ThumbnailGenerator` (additive)

A reusable, `Sendable` generator that composes the video **once** and holds a single `AVAssetImageGenerator`, so a scrubber requesting dozens of frames pays the composition + generator-allocation cost once instead of per call (today's `Video/thumbnail(at:)` re-runs `PlaybackComposer.compose` *and* builds a fresh generator on every call).

```swift
public actor ThumbnailGenerator {
    // Built via Video.thumbnailGenerator(); composes once, reuses one generator.

    /// Single frame at a composition time. Honors crop / transitions / preset
    /// resolution exactly like Video.thumbnail(at:). Overlays are NOT baked in
    /// (same AVAssetImageGenerator constraint as the existing one-shot path).
    public func thumbnail(at time: CMTime) async throws -> PlatformImage
    public func thumbnail(at seconds: TimeInterval) async throws -> PlatformImage

    /// Batch / filmstrip: stream frames as each becomes ready, backed by
    /// AVAssetImageGenerator.images(for:). Order of emission is not guaranteed;
    /// each Frame carries its requestedTime so callers can place it.
    public nonisolated func thumbnails(at times: [CMTime]) -> AsyncThrowingStream<Frame, Error>

    /// Cancel all in-flight generation (cancelAllCGImageGeneration()).
    public func cancel()

    public struct Frame: Sendable {
        public let requestedTime: CMTime
        public let actualTime: CMTime
        public let image: PlatformImage
    }
}

extension Video {
    /// Compose once and return a reusable generator for scrubbing / filmstrips.
    public func thumbnailGenerator() async throws -> ThumbnailGenerator
}
```

- **`Video/thumbnail(at:)` delegates.** Rewritten to `try await thumbnailGenerator().thumbnail(at: time)` — one code path, no duplicated `AVAssetImageGenerator` setup. Output identical (same generator config: `appliesPreferredTrackTransform`, zero tolerances, the playback `videoComposition`). The one-shot convenience stays for callers rendering a single frame.
- **Actor, not class.** Generation mutates shared `AVAssetImageGenerator` state and supports cancellation; an actor gives Swift-6-clean isolation. `thumbnails(at:)` is `nonisolated` and returns a stream whose producer drives `images(for:)`.
- **Platform.** `image(at:)` async and `images(for:)` (AsyncSequence) are both iOS 16 / macOS 13 — at the package floor, no `@available` gymnastics.
- Tests: reuse (two `thumbnail(at:)` calls succeed against one generator), batch stream yields one `Frame` per requested time, `Video/thumbnail(at:)` parity with the generator path, cancel() is a no-throw no-op when idle.

### Tier 2 — Remove the three overdue deprecations (breaking)

| Removed (was `@available(*, deprecated …)`) | Replacement |
|---|---|
| `VideoClip.speed(_ rate: Double)` | `speed(.flat(rate))` |
| `VideoClip.speed(curve: Animation<Double>)` | `speed(.curved(animation))` |
| `VideoClip.filterAnimation(at index: Int, _:)` | `filterAnimation(for: FilterID, _:)` |

Call-site migration (all internal — examples + tests; no consumer code in this repo):
- **Examples** (5 sites): `SimpleEditor/ContentView.swift`, `V041Showcase`, `V030Showcase`, `V020Showcase` — `.speed(x)` → `.speed(.flat(x))`.
- **Tests** (~10 files): `.speed(2.0)` → `.speed(.flat(2.0))`, `.speed(curve: c)` → `.speed(.curved(c))`.
- **`SpeedEnumTests`** has tests that *specifically assert the deprecated overloads dispatch* (`.speed(2.5) as VideoClip`, `.speed(curve:)`); these lose their reason to exist — delete them (the canonical `.speed(.flat/.curved)` paths are covered in the same suite).
- **`AnimationClearingModifiersTests`** index-based `filterAnimation(at:)` tests are **redundant** with `FilterIDTests`' keyed coverage (round-trip, nil-clear, unknown-ID no-op all exist there) — delete the index block rather than migrate; the out-of-range-index no-op has no keyed analogue (there's no "index 99") and is already covered by `testFilterAnimationForUnknownIDIsNoOp`.
- **Stale doc ref:** `Clip+FilterID.swift:36` references the deprecated `filterAnimation(at:_:)` — update.

### Tier 3 — Release prep + tag v0.14.0

- CHANGELOG: `Added` (ThumbnailGenerator surface) + `Removed` (the three deprecations, with the one-line migration for each). First release with a `Removed` section.
- ROADMAP: v0.14 ✓ shipped; restate v1.0 as a **pure lock — no code changes**.
- README status block; DocC index gains `ThumbnailGenerator` + `Video/thumbnailGenerator()`.
- develop→main → tag → GH release → reset develop. CI stays disabled (verify locally); admin-bypass merges.

### Risks

- **Downstream breakage from the removals.** reels-studio / kadr-ui may still call `.speed(Double)` or the index-based `filterAnimation`. They're separate repos on their own version tracks; the deprecation has shipped since v0.11, and the migration is a mechanical find-replace. Flag in the release notes; those repos bump their kadr floor to 0.14 when they migrate.
- **Thumbnail surface lock-in.** Whatever `ThumbnailGenerator` ships here is frozen at v1.0. Keep it minimal and obvious (single + batch + cancel); resist adding caching / pre-warming knobs now — additive later if a real need appears.
- **Actor + `AsyncThrowingStream` + non-Sendable `AVAssetImageGenerator`.** `images(for:)` is the supported batch path and is safe to drive from the stream's producer; the actor serializes single-frame calls. Pin a test that a batch stream and the actor don't deadlock when interleaved.

## v1.4 — `Video.diagnose()`

**Status:** Implemented for 1.4. The RFC (#232) was accepted as written, with all three
review questions settled its way: the info-level checks ship, `ClipReference` stays, and
the crop threshold is 10%. Where the code differs from the text below, see
"As implemented" at the end of this section.

### Motivation

AVFoundation fails late and opaquely. A portrait clip used to come out sideways with no
error; a 60 fps source quietly becomes 30 fps; an HDR clip is converted to SDR; an
export on the iOS Simulator with an overlay throws only after the whole composition is
built; `-11800` explains nothing. Every one of these is knowable *before* rendering, from
the composition and its sources' metadata.

`diagnose()` reports them up front, each with a fix. It serves three readers:

- **People**, who see "source is 60 fps, export is 30 fps: use `.preset(.custom(…frameRate: 60…))`"
  instead of filing an issue.
- **Coding agents**, which can run it after writing a composition and correct themselves.
  This is the point of Plan C in the growth plan.
- **kadr itself**: the planned `kadr inspect` CLI and `kadr-mcp` server print the same list.

### API

```swift
extension Video {
    /// Reads every source's metadata and reports anything that will make the export differ
    /// from what the composition seems to ask for. Never renders, never throws: a source
    /// it can't read is itself a diagnostic.
    public func diagnose() async -> [Diagnostic]
}

public struct Diagnostic: Sendable, Hashable, CustomStringConvertible {
    public enum Severity: Int, Sendable, Comparable { case info, warning, error }

    /// What was found. A struct, not an enum, so new checks can ship in a minor
    /// release without breaking anyone's exhaustive `switch`.
    public struct Kind: RawRepresentable, Sendable, Hashable {
        public let rawValue: String
        public init(rawValue: String)
    }

    public let kind: Kind
    public let severity: Severity
    /// One sentence on what will happen.
    public let message: String
    /// One sentence on what to change, with the modifier to use. `nil` when there is
    /// nothing to change (an `.info`).
    public let fix: String?
    /// The clip it concerns, when it concerns one: its ``ClipID`` if it has one, and its
    /// position in the builder (`[2]`, `[3].clips[0]` inside a Track) either way.
    public let clip: ClipReference?
}
```

`description` is the single line a person or agent reads:
`warning [frameRateDowngrade] clip [1]: source is 59.94 fps, export is 30 fps. Fix: …`

### The first checks

All of them read metadata only (`AVURLAsset` tracks, format descriptions, the DSL tree).

| Kind | Severity | Condition | Fix |
|---|---|---|---|
| `unreadableSource` | error | A `VideoClip` URL is missing, not a file URL, or has no video track | Check the URL; `SampleMedia.movieFileURL()` for a placeholder |
| `overlaysOnSimulator` | error | Overlays or a watermark, on an iOS Simulator before 27.0 (the export will throw, see <doc:KnownPlatformIssues>) | Export on a device or macOS; previews still work |
| `frameRateDowngrade` | warning | A source's nominal frame rate is above the preset's | `.preset(.custom(…, frameRate: 60, …))` |
| `variableFrameRate` | warning | A source's frame durations vary (`minFrameDuration` well below `1 / nominalFrameRate`) | None needed for correctness; frames are resampled to the preset's rate. Explains stutter |
| `hdrToSDR` | warning | A source's transfer function is HLG or PQ; export is 8-bit SDR until 1.5 | None yet (kadr 1.5 adds HDR export) |
| `ignoredCompositor` | warning | `compositor(_:)` is set but the composition is single-track, so the engine never runs it | Put the clips on a `Track` or use `.at(time:)` |
| `aspectFillCrop` | info | A source's displayed aspect differs from the preset's by more than 10%, so filling crops it | `.preset(…)` with a matching shape, or a clip `Transform` with a smaller `scale` |
| `filterPreRender` | info | Clip filters run in a separate pre-render pass (one extra encode) | Nothing; it's a cost note |

`rotatedSource` from the original list is left out on purpose: since 1.1.2 rotated
sources export upright, so there's nothing left to warn about.

### Decisions

- **Never throws.** A diagnostic tool that fails on the input it's meant to diagnose is no
  use. Unreadable sources become `.error` diagnostics.
- **Sorted by severity, then builder order**, so `diagnose().first` is the worst problem.
- **Messages are API-adjacent, not API.** `kind` and `severity` are stable; message and
  fix wording may improve in any release. Tests and agents should match on `kind`.
- **No automatic call from `export(to:)`.** Exports already throw on the `.error` cases.
  Running the checks on every export would add metadata loads to the hot path.
  `Exporter` may grow an opt-in later.
- **`ClipReference`**: a small public struct (`id: ClipID?`, `path: [Int]`) rather than
  an existential `any Clip`, so a diagnostic stays `Sendable` and `Hashable`.

### Out of scope

- Fixing anything automatically. `diagnose()` reports; it doesn't rewrite the `Video`.
- Audio checks (sample-rate mismatches, clipping): kadr-audio owns loudness, so they
  belong with its 0.8 shims.
- The CLI and MCP server (`kadr-arp`), which build on this.

### Tests

One fixture per check, in the style of `VideoOrientationTests`: a generated clip with the
property (60 fps, VFR timestamps, HLG-tagged format description), and an assertion on
`kind` and `severity`. A clean composition must return `[]`. The Simulator check is
covered by the existing `SimulatorOverlayExportTests` conditions.

### As implemented

- **Variable frame rate is measured, not inferred from `minFrameDuration`.** One short
  frame (a trimmed last frame, an edit) sets `minFrameDuration` on a constant-rate file.
  `diagnose()` walks the sample table with a sample cursor instead (still no decoding)
  and compares the 5th and 95th percentile frame intervals. It reports when they differ
  by more than 10%. This is the measurement `kadr inspect` uses.
- **Frame-rate downgrade counts speed.** A 60 fps source at `.speed(0.5)` shows 30
  different frames a second, so it fits a 30 fps export and isn't reported.
- **One report per source per check.** A file used by ten clips is reported once, at
  the first clip that uses it, not ten times. `filterPreRender` is still per clip,
  because each clip pays for its own pass.
- **No `aspectFillCrop` for a clip with a transform.** A transform means the clip is
  being laid out by hand, so its crop is deliberate.
- `hdrToSDR` has no fix (`fix == nil`): there is nothing to change until HDR export exists.
- `ignoredCompositor` asks `CompositionBuilder.usesMultiTrackPath(_:)`, which `build`
  now uses too, so the check and the engine can't disagree.

## v1.5 — Open engine

**Status:** Implemented on `develop` for 1.5 (#245–#252) and validated; see "As
implemented" at the end of this section. Written for 1.4; retargeted to 1.5 after 1.4.0
shipped `Video.diagnose()`.

### Motivation

kadr can be extended in two places today, and both are narrow:

- **`Compositor`** works on `VideoClip` only, and it doesn't run where it seems to. Each clip with a compositor
  (or a filter) is first re-encoded to an 8-bit H.264 file by `FilterProcessor`. That encode covers the whole
  source file, not the trimmed part, and preview and thumbnails pay for it too. Inside that pass,
  `CompositorContext.time` is source time and `renderSize` is the source's size, though the docs promise
  composition time and the canvas.
- **`MultiInputCompositor`** receives a bare `[CIImage]` with no identity, and it runs only on the multi-track
  path. On a single-track composition it's silently ignored, which is what `diagnose()`'s `ignoredCompositor`
  check reports.

Several things can't be extended at all:

- **Clips:** an unknown `Clip` conformer is silently dropped. Its `duration` is still counted, so
  `Video.duration` and the exported file disagree.
- **Overlays:** an unknown `Overlay` draws as an empty layer.
- **Transitions:** a closed enum.
- **Crop and mask:** anonymous `any Compositor` values, so kadr-persistence can't save them. A project with a
  per-clip crop loses it on save.

kadr-pro's first modules are Animated Captions, Smart Reframe and later Cutout and an Effect Pack. Each needs an
extension point. The architecture plan's rule is that **Pro uses only public API**: no `@_spi`, no `@testable`.
Whatever Pro needs, everyone gets.

### Goals

1. A `VideoEffect` that runs **per frame inside the compositor**, with no pre-render pass, on every visual clip,
   every `Track` and the whole `Video`. It is prepared once and asynchronously, with the clip's identity and
   source.
2. A `RenderableClip`: a clip whose frames come from code rather than a file.
3. A `TransitionEffect`: a two-input transition, used through a new clip type (the enum stays frozen).
4. An `OverlayRenderable`: an overlay drawn per frame by code.
5. Effects with identity, so persistence can save, restore and preserve them. Crop and mask become public,
   inspectable effects.
6. Loudness measurement in core, streaming and correct at every sample rate.
7. **No change for compositions that use none of this.** The existing build paths stay exactly as they are.

### Non-goals

- **Colour management, 10-bit and HDR export.** These are 1.6, and this design must not block them. The compositor
  stays 8-bit BGRA in 1.5.
- **Moving built-in overlays (text, image, sticker) into the compositor.** Also 1.6.
- **Declaring the protocols stable.** That happens at 1.6, once Pro has used them. Until then they evolve only
  additively (see Evolution below), so 1.5 → 1.6 breaks nobody.

### The compositor path

Every goal above needs the same thing: frames passing through kadr's own `AVVideoCompositing` with enough
information to run per-clip code. Today `KadrVideoCompositor` gets only the multi-input compositor and track
content ranges. Per-clip transform and opacity are baked into AVFoundation layer instructions and read back.

1.5 adds a **fourth build path, the compositor path**. `CompositionBuilder.build` takes it when the composition
needs anything the built-in compositor can't do:

- any clip with an effect, a filter or a `Compositor`;
- a `Track` or `Video` effect;
- a `RenderableClip`, an `EffectTransition` or an `OverlayRenderable`;
- a `MultiInputCompositor`. This fixes `ignoredCompositor`: on this path a single-track composition runs the
  compositor too.

Otherwise the simple, transitions and multi-track paths run unchanged, so every existing composition with
none of these exports exactly as it does today.

On the compositor path:

- **Each visual clip gets its own source track**, or an empty one for a `RenderableClip`. The instruction carries a
  `LayerPlan` per track: the clip's time range, its `ClipID`, its effects (already prepared), its layout and
  animations, its group (`Track`), and any transition it takes part in.
- **Per frame, the compositor works in this order:**
  1. For each active layer, build the frame: the source frame, upright, or the renderable's frame.
  2. Apply the clip's **filters** and filter animations, then its legacy **`Compositor`s**, then its
     **effects**, in clip space.
  3. **Place** it on the canvas: aspect-fill, then transform and opacity.
  4. **Transitions** combine the outgoing and incoming placed frames with their `TransitionEffect`.
  5. Each `Track` group is composited, then its **track effects** are applied.
  6. All groups are combined with the `MultiInputCompositor`, or by alpha in declaration order.
  7. **Video effects** are applied, then **renderable overlays**.
  8. The result is rendered into the output buffer.
- **`FilterProcessor` is retired on this path**, so filters cost no encode. It stays only for `reversed()`, which
  needs the frames read backwards.
- **Built-in transitions** (dissolve, fade and slide) are rendered here as internal `TransitionEffect`s, with the
  same timing and overlap as today. This removes the recursive pre-render that transitions inside a `Track`
  need now.
- **One `CIContext` and one `MTLDevice`** are created per export or preview and shared by every effect through
  the preparation context. Today it's a `CIContext()` per compositor instance.

Preview runs the same compositor, so effects, renderable clips and renderable overlays show in an `AVPlayer` as
well as in the exported file. Built-in overlays still don't show in preview until 1.6.

### API

**Effects**

```swift
/// Code that changes a clip's frames, a Track's or the whole video's. Runs per frame in the compositor.
public protocol VideoEffect: Sendable {
    /// Called once per export or preview, before the first frame, for each place the effect is used.
    /// Slow work goes here: loading a model, analysing the source. The default returns `self`.
    func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer
}

/// The prepared effect. Called once per frame, synchronously, on the render queue.
public protocol VideoEffectRenderer: Sendable {
    func render(_ image: CIImage, context: EffectContext) -> CIImage
}

extension VideoEffect where Self: VideoEffectRenderer {
    public func prepare(for target: EffectTarget, in setup: EffectSetup) async throws -> any VideoEffectRenderer { self }
}

public struct EffectSetup: Sendable {        // one per export or preview
    public let renderSize: CGSize
    public let frameRate: Int
    public let ciContext: CIContext           // shared; render intermediates with it
    public let device: (any MTLDevice)?
}

public enum EffectTarget: Sendable {          // where the effect is attached
    case clip(EffectClipInfo)                 // id, duration, source URL and source time range, if from a file
    case track(ClipID?)
    case video
}

public struct EffectContext: Sendable {       // per frame; a struct so fields can be added in minor releases
    public let time: CMTime                   // relative to the clip, Track or video it's attached to
    public let compositionTime: CMTime
    public let duration: CMTime               // of that clip, Track or video
    public let renderSize: CGSize             // the canvas
}
```

- A **stateless effect** conforms to both `VideoEffect` and `VideoEffectRenderer` and writes one method.
- A **stateful one**, such as Smart Reframe, analyses the source in `prepare` and returns a renderer holding the
  result. `prepare` runs for each place the effect is used, so one effect value can be shared between clips.
- Per-frame `render` is **synchronous**, for the same reason as `Compositor` in v0.5: async per frame at
  export rate is a footgun, and the heavy work belongs in `prepare`.
- Effects are attached with **`.effect(_:)`** on `VideoClip`, `ImageClip`, `TitleSequence`, `Track` and `Video`,
  and read back with `effects: [any VideoEffect]`. Clip effects work in **clip space**: the upright source frame,
  at its own size, before placement. Track and Video effects work on the canvas.

**Identity**

```swift
/// A stable, namespaced name for an effect type: "kadr.crop", "com.example.grain".
public struct EffectTypeID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral { … }

/// An effect persistence can save: it names its type, and its parameters are public and Codable.
public protocol IdentifiedEffect: VideoEffect, Codable {
    static var typeID: EffectTypeID { get }
}
```

- Core only defines identity. kadr-persistence 0.7 keeps the registry: `typeID` → decoder. An effect it can't
  decode is **preserved** as an opaque payload and written back unchanged on save, not dropped.
- `"kadr."` is reserved for built-ins.
- **Crop and mask become `CropEffect` and `MaskEffect`**: public structs with readable parameters. `crop(at:size:anchor:)`
  and `mask(_:)` produce them, and append to `effects` instead of `compositors`.
  - `MaskEffect` holds a `CIImage`, so it isn't `Codable` in core. Persistence stores its image through the
    `ImageStore` it already has.
  - These two run as effects, so they no longer cost a pre-render either.

**Renderable clips**

```swift
/// A clip whose frames come from code. Its length is `duration`, which must be more than zero.
public protocol RenderableClip: Clip {
    func prepare(in setup: EffectSetup) async throws -> any ClipFrameSource
}

public protocol ClipFrameSource: Sendable {
    /// The frame at `time`, clip-relative. Placed like any clip: aspect-fill, then transform and opacity.
    func frame(at time: CMTime, context: EffectContext) -> CIImage
}
```

A renderable clip takes effects, transforms, `at(time:)`, Tracks and transitions like any clip. An unknown
`Clip` that is not a `RenderableClip` now **throws** (`KadrError.unsupportedFormat`, naming the type) instead of
being dropped, and `diagnose()` reports it as `unsupportedClip`. `KadrError` is frozen, so no new case is added.

**Transitions**

```swift
public protocol TransitionEffect: Sendable {
    /// `progress` goes from 0 (all outgoing) to 1 (all incoming), linearly. Both images are placed on the canvas.
    func render(from outgoing: CIImage, to incoming: CIImage, progress: Double, context: EffectContext) -> CIImage
}

/// A transition drawn by a `TransitionEffect`. It overlaps its clips by `duration`, as a dissolve does.
public struct EffectTransition: Clip {
    public init(_ effect: any TransitionEffect, duration: CMTime)
    public init(_ effect: any TransitionEffect, duration: TimeInterval)
}
```

`Transition` stays a frozen enum. `EffectTransition` is placed by the same rules: between two clips, never
first or last, and shorter than either. The rules move from `Transition` into an internal protocol both
conform to.

**Renderable overlays**

```swift
/// An overlay drawn per frame by code. Positioned like any overlay: `position`, `size`, `anchor`,
/// `opacity`, `visibilityRange`.
public protocol OverlayRenderable: Overlay {
    func prepare(in setup: EffectSetup) async throws -> any OverlayFrameSource
}

public protocol OverlayFrameSource: Sendable {
    /// The overlay's image at `time` (composition time), or `nil` to draw nothing on that frame.
    func image(at time: CMTime, context: EffectContext) -> CIImage?
}
```

- Drawn in the compositor, so it **shows in preview** and isn't affected by the Simulator's Core Animation crash.
- In 1.5 renderable overlays draw **below** the built-in ones, which are still Core Animation. 1.6 moves the
  built-ins into the compositor and then follows declaration order.
- An unknown `Overlay` that isn't renderable **throws**, as an unknown clip does.

**Loudness, moved from kadr-audio**

```swift
public struct LoudnessMeasurement: Sendable, Equatable { integratedLUFS: Double; isSilent: Bool }
public enum Loudness {
    public enum Target { case social, podcast, broadcast, custom(Double) }
    public static func measure(url: URL) async throws -> LoudnessMeasurement     // streaming
    public static func integrated(samples: [Float], sampleRate: Double, channels: Int) -> LoudnessMeasurement
    public static func gain(from: LoudnessMeasurement, to: Target) -> Double
}
extension AudioTrack { public func normalized(from: LoudnessMeasurement, to: Loudness.Target) -> AudioTrack }
public enum AudioFile { public static func inspect(_ url: URL) async throws -> AudioFileInfo }
```

- **The same API as kadr-audio's.** kadr-audio 0.8 keeps deprecated typealiases for one minor.
- **Streaming:** `measure` reads in chunks and keeps only the 400 ms gating blocks. Memory is about 5 kB per
  minute (600 overlapping blocks of 8 bytes), where today it's about 0.5 GB for 5 minutes.
- **Correct at every sample rate:** the K-weighting filter is designed from the file's sample rate with BS.1770's
  analogue prototype. Today 48 kHz coefficients are used for every rate, which is the 44.1 kHz error.
- **Fast:** the biquads use Accelerate (`vDSP`).
- Tested against the EBU Tech 3341 conformance signals at 44.1 and 48 kHz.

### Evolution

The protocols are new in 1.5 and declared stable in 1.6. Between the two they change **only additively**: new
fields on the context and setup structs, and new requirements that have default implementations. That's
what the context structs are for. Anything that can't be done additively is found by the validation spike,
before 1.5 ships.

### Validation

Before 1.5 is released, a throwaway package **outside this repository** builds five things against the public
API only:

- a film-grain `VideoEffect` that uses the shared `MTLDevice`;
- a source-analysing effect that crops to a box found in `prepare`, the shape of Smart Reframe;
- a gradient `RenderableClip`;
- a wipe `EffectTransition`;
- a word-by-word caption `OverlayRenderable`.

If any of them needs `@testable` or internal access, the extension point isn't done.

### Order of work within 1.5

1. **The compositor path**, with filters, legacy compositors, built-in transitions and the multi-input compositor
   on it. It must pass every existing filter, transition and compositor test on the new path, plus pixel
   comparisons against the old path.
2. **`VideoEffect`**, `EffectTypeID`, `IdentifiedEffect`, and the public `CropEffect` and `MaskEffect`.
3. **`TransitionEffect`** and `EffectTransition`.
4. **`RenderableClip`**, and unknown clips throwing.
5. **`OverlayRenderable`**, and unknown overlays throwing.
6. **Loudness in core.**
7. **The validation spike**, then release. Then kadr-persistence 0.7 (registry) and kadr-audio 0.8 (typealiases).

Each step is its own PR and ships nothing public until it's tested. Steps 1 and 6 are independent of the rest.

### Decisions for review

1. **Video-level effects**, not just clip and Track ones. Proposed: yes, because colour grades and film grain apply
   to the whole video.
2. **Filters stop pre-rendering** on the compositor path, which saves an encode per filtered clip. The output can
   differ very slightly (no H.264 round trip in between), and a pixel test bounds the difference.
3. **Legacy `Compositor` context on the new path:** composition time and canvas size, as documented. Today a
   pre-rendered compositor gets source time and source size. Proposed: as documented, called out in the
   CHANGELOG.
4. **Renderable overlays below built-in overlays** until 1.6. Proposed: accept it and document it.
5. **Two-phase effects** (`prepare` returns a renderer) rather than one protocol with a `prepare()` that mutates
   state. Proposed: two-phase. It keeps renderers immutable and `Sendable`, and lets one effect value serve many
   clips.
6. **Unknown clips and overlays throw** with an existing `KadrError` case, as above. This changes behaviour (they
   were dropped silently), but anything that relied on it was already producing the wrong file.

### Risks

- **Empty source tracks.** A `RenderableClip` needs the compositor to be called for frames where no source track
  has media. `AVVideoCompositing` does call it for any instruction time range, but this is the first thing step 1
  proves.
- **Speed.** The built-in compositor is hardware-accelerated layer compositing; Core Image per frame costs more.
  Only compositions that need the new path take it, and `KadrBenchmarks` gets a filtered-clip export to show it
  is faster than today's pre-render.
- **Scope.** This is the largest change since 1.0. The order of work keeps each step shippable and reversible.

### As implemented

All six review decisions were taken as proposed. The work landed in eight PRs:

| PR | Step | What |
|---|---|---|
| #245 | 1a | Clip filters and `Compositor`s run per frame in `KadrVideoCompositor` (`LayerWork`). A filtered clip exports in half the time. |
| #246 | 1b | The transitions route draws in the compositor when it has work. `FilterProcessor` is deleted. |
| #247 | 2a | `VideoEffect` on clips; `EffectTypeID`/`IdentifiedEffect`; `CropEffect`/`MaskEffect` |
| #248 | 2b | `Track` and `Video` effects (`GroupEffects`) |
| #249 | 3 | `TransitionEffect`/`EffectTransition`, with an internal `TransitionClip` for placement |
| #250 | 4 | `RenderableClip`/`ClipFrameSource`; unknown clips throw |
| #251 | 5 | `OverlayRenderable`/`OverlayFrameSource`; unknown overlays throw |
| #252 | 6 | Loudness in core, with filters designed per sample rate, streaming |

Where the code differs from the text above:

- **No fourth builder.** The compositor path is the existing multi-track and
  transitions builders with `KadrVideoCompositor` engaged (`Route.multiTrack(inCompositor:)`,
  `.transitions(inCompositor:)`). The transitions route converts its built-in
  instructions; their opacity and transform ramps are read back by `LayerGeometry`.
- **The compositor has no working colour space.** In linear light, `CIColorCube`
  filters (LUT, chroma key) see different values from the pre-render pass, and a key
  left about a fifth of a green screen. Colour management is 1.6.
- **Renderable clips use a placeholder**, not an empty source track: a one-frame black
  movie at the clip's size, stretched to its duration. This removed the RFC's first risk
  rather than testing it.
- **`EffectTarget` declares `.track` and `.video` from 2a**, so the public enum didn't
  grow after release.
- **`ignoredCompositor` and `filterPreRender` are no longer reported**: neither can happen.
- **Transitions inside multi-track pieces** (first deferred, then done before the
  release). On the multi-track route a chain with transitions, and a Track with
  transitions, are laid out on two alternating tracks and drawn by the compositor as
  one layer (`TransitionGroup`): each playing clip placed on the preset's frame over
  black, the transition drawn as AVFoundation drew it, then the Track's effects and
  opacity, then the video's crop. These are the frames the per-piece pre-render made,
  without its encode, and the piece is one input to a `MultiInputCompositor`, as the
  file was. `bakingLayout`, which pre-rendered each laid-out clip in such a chain, is
  gone with it. Only a Track that holds Tracks is still pre-rendered.

### Validation

A throwaway package outside the repository, depending on kadr by path with a plain
`import Kadr`, built the five things listed above:

- a film grain that makes a noise texture on `EffectSetup.device` and is an `IdentifiedEffect`;
- an effect that reads the clip's source frame in `prepare` and crops to the brighter half;
- a gradient `RenderableClip`;
- a wipe `EffectTransition`;
- word-by-word captions as an `OverlayRenderable`.

One export used all of them together (clip, Track and video effects, the wipe, the
renderable clip and the captions), and it passed `diagnose()` with no errors. The
exported length was right, the frames showed each piece, and preview built too.
**Nothing needed `@testable` or internal access.**

Two rough edges, both documented rather than changed:

- In a file that also imports SwiftUI, `Anchor` is ambiguous, so an `Overlay`
  conformance writes `Kadr.Anchor`.
- A `RenderableClip` can't take `.effect(_:)` itself; put it in a `Track` and give the
  Track the effects.

### Before 1.5 ships

- kadr-persistence 0.7 saves effects (`CropEffect`, `MaskEffect`, identified effects,
  others preserved). With kadr 1.5 and kadr-persistence 0.6, a crop would be dropped on
  save without a word.
- kadr-audio 0.7.3 caps kadr below 1.5, and kadr-audio 0.8 aliases the loudness names to
  kadr's. Otherwise kadr 1.5 and kadr-audio 0.7 would be ambiguous in one file.
