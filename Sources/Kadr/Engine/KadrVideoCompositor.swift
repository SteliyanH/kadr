import Foundation
import AVFoundation
import CoreMedia
import CoreImage
import CoreGraphics

/// Custom `AVVideoCompositing` implementation that hands per-frame compositing duties
/// off to the user's ``MultiInputCompositor`` (or the built-in ``AlphaCompositeBlender``
/// when none is set).
///
/// **Lifecycle.** AVFoundation instantiates this class itself via the
/// `customVideoCompositorClass` property on `AVMutableVideoComposition`; we don't get to
/// pass state via `init`. The active `MultiInputCompositor` is plumbed through a custom
/// ``KadrVideoCompositionInstruction`` subclass — each instruction carries its own
/// compositor reference, retrieved in `startRequest`.
///
/// **Threading.** AVFoundation calls `startRequest` from a background queue. We hop to
/// our own render queue to bound parallelism and serialize against
/// `renderContextChanged` updates.
internal final class KadrVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {

    // MARK: - Pixel format negotiation

    /// Pixel format AVFoundation should deliver source frames in. BGRA matches what
    /// `CIImage(cvPixelBuffer:)` consumes most efficiently; matches the format the
    /// existing v0.5 single-track pipeline implicitly uses.
    var sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]

    /// Pixel format we render the composited output in. Same as source.
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]

    // MARK: - Render context + queues

    private let renderQueue = DispatchQueue(label: "com.kadr.video-compositor.render", qos: .userInitiated)
    private let renderContextQueue = DispatchQueue(label: "com.kadr.video-compositor.context", qos: .userInitiated)

    private var renderContext: AVVideoCompositionRenderContext?
    private var shouldCancelAllRequests = false
    /// No working colour space: filters see the decoded, gamma-encoded values, as they
    /// did in the pre-render pass kadr used before 1.5 and as AVFoundation's own
    /// compositor blends them. `CIColorCube` filters (`LUT`, `ChromaKey`) are defined on encoded
    /// values, so in a linear working space they shift colours, and a chroma key leaves
    /// a fifth of a green screen behind. Colour management is planned for 1.6.
    private let ciContext = CIContext(options: [.workingColorSpace: NSNull()])

    /// Output color space for `ciContext.render(...)`. Hoisted out of the per-frame
    /// path (v0.13): `CGColorSpaceCreateDeviceRGB()` returns the same device-RGB space
    /// on every call, so allocating it once per compositor instead of once per frame
    /// removes ~`fps × duration` throwaway allocations from the export hot path with no
    /// change to rendered output.
    private let outputColorSpace = CGColorSpaceCreateDeviceRGB()

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderContextQueue.sync {
            self.renderContext = newRenderContext
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        renderQueue.sync {
            shouldCancelAllRequests = true
        }
        renderQueue.async { [weak self] in
            self?.shouldCancelAllRequests = false
        }
    }

    // MARK: - Per-frame compositing

    func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
        renderQueue.async { [weak self] in
            guard let self else { return }
            if self.shouldCancelAllRequests {
                asyncVideoCompositionRequest.finishCancelledRequest()
                return
            }
            self.process(request: asyncVideoCompositionRequest)
        }
    }

    private func process(request: AVAsynchronousVideoCompositionRequest) {
        guard let renderContext = renderContextQueue.sync(execute: { self.renderContext }) else {
            request.finish(with: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Custom video compositor missing render context"]
            ))
            return
        }

        // Pull our custom instruction; fall back to the default blender if it's missing.
        let instruction = request.videoCompositionInstruction as? KadrVideoCompositionInstruction
        // Time-windowed compositor selection (v0.7): when the instruction declares a
        // window and the request's composition time falls outside it, run the default
        // alpha-composite blender instead of the user's compositor for this frame.
        let useUserCompositor: Bool = {
            guard instruction?.multiInputCompositor != nil else { return false }
            guard let window = instruction?.compositorWindow else { return true }
            return window.containsTime(request.compositionTime)
        }()
        let compositor: any MultiInputCompositor
        if useUserCompositor {
            compositor = instruction!.multiInputCompositor!
        } else {
            compositor = AlphaCompositeBlender(modes: [])
        }

        // Pull each track's source frame in instruction declaration order. AVFoundation
        // returns the buffer in the format we requested via `sourcePixelBufferAttributes`.
        // A track outside its content window is skipped: AVFoundation keeps handing out
        // its last frame after the media ends (issue #206).
        //
        // Source frames arrive raw — stored pixels at their stored size — so each is
        // drawn through its layer instruction first (orientation, fill, crop, clip
        // transforms, opacity), as the built-in compositor would.
        var images: [CIImage] = []
        var drawnTrackIDs: [CMPersistentTrackID] = []
        let trackIDs = instruction?.clipTrackIDs ?? []
        for trackID in trackIDs {
            // A run of clips with transitions is one layer, drawn where its first track sits.
            if let instruction, let group = instruction.transitionGroups.first(where: { $0.trackIDs.contains(trackID) }) {
                guard trackID == group.trackIDs.first,
                      let image = draw(group, in: instruction, for: request, renderSize: renderContext.size)
                else { continue }
                images.append(image)
                drawnTrackIDs.append(trackID)
                continue
            }
            if let range = instruction?.contentRanges[trackID],
               !range.containsTime(request.compositionTime) {
                continue
            }
            guard let pixelBuffer = request.sourceFrame(byTrackID: trackID) else { continue }
            var image = CIImage(cvPixelBuffer: pixelBuffer)
            // The clip's filters and compositors, on the frame as stored, before it's placed.
            if let work = instruction?.layerWork[trackID]?.first(where: { $0.range.containsTime(request.compositionTime) }) {
                image = work.apply(to: image, at: request.compositionTime, renderSize: renderContext.size)
            }
            if let geometry = instruction.flatMap({ geometry(for: trackID, in: $0) }) {
                image = geometry.place(image, at: request.compositionTime, renderSize: renderContext.size)
            }
            // A clip placed in a region is cut off at its edges.
            if let instruction, let layout = instruction.layout(for: trackID, at: request.compositionTime) {
                image = layout.draw(image, frameHeight: renderContext.size.height, offset: instruction.cropOffset)
            }
            // A Track's effects, on its clips placed on the video's frame.
            if let effects = instruction?.trackEffects[trackID] {
                image = effects.apply(to: image, at: request.compositionTime, renderSize: renderContext.size)
            }
            images.append(image)
            drawnTrackIDs.append(trackID)
        }

        // A custom transition draws its two tracks into one image, where the outgoing
        // one was in the stack.
        if let transition = instruction?.customTransition {
            images = transition.draw(images, trackIDs: drawnTrackIDs, at: request.compositionTime, renderSize: renderContext.size)
        }

        // Run the user's (or default) compositor. The default one mixes each layer in
        // its clip's blend mode.
        let context = CompositorContext(
            time: request.compositionTime,
            renderSize: renderContext.size
        )
        var output: CIImage
        if !useUserCompositor, let instruction, !instruction.blendModes.isEmpty, images.count == drawnTrackIDs.count {
            let modes = drawnTrackIDs.map { instruction.blendMode(for: $0, at: request.compositionTime) }
            output = AlphaCompositeBlender(modes: modes).process(images: images, context: context)
        } else {
            output = compositor.process(images: images, context: context)
        }
        // The video's effects, on every clip composited — the frame as it's written:
        // opaque, black where nothing is drawn. Mid-dissolve the composite is
        // translucent (each side faded by its ramp), and an effect that reads colour
        // and alpha apart would come out darker there.
        // A transparent video keeps its clear areas, and its effects see them as such.
        if let effects = instruction?.videoEffects {
            let frame = CGRect(origin: .zero, size: renderContext.size)
            if instruction?.isTransparent != true {
                output = output.composited(over: CIImage(color: .black).cropped(to: frame))
            }
            output = effects.apply(to: output, at: request.compositionTime, renderSize: renderContext.size)
        }
        // Overlays drawn by code, over everything.
        for overlay in instruction?.overlays ?? [] {
            output = overlay.draw(over: output, at: request.compositionTime, renderSize: renderContext.size)
        }

        // Built-in overlays, rendered by Core Animation as a track of their own, on top.
        if let trackID = instruction?.overlayTrackID, let pixelBuffer = request.sourceFrame(byTrackID: trackID) {
            output = CIImage(cvPixelBuffer: pixelBuffer).composited(over: output)
        }

        // Render the result CIImage into a fresh CVPixelBuffer from the render pool.
        guard let outputBuffer = renderContext.newPixelBuffer() else {
            request.finish(with: NSError(
                domain: "Kadr", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate output pixel buffer"]
            ))
            return
        }
        let bounds = CGRect(origin: .zero, size: renderContext.size)
        ciContext.render(
            output,
            to: outputBuffer,
            bounds: bounds,
            colorSpace: outputColorSpace
        )
        request.finish(withComposedVideoFrame: outputBuffer)
    }

    // MARK: - Transition groups

    /// A ``TransitionGroup`` at the request's time: each of its playing clips through
    /// its filters and placed on the group's canvas, then drawn as one image.
    private func draw(
        _ group: TransitionGroup,
        in instruction: KadrVideoCompositionInstruction,
        for request: AVAsynchronousVideoCompositionRequest,
        renderSize: CGSize
    ) -> CIImage? {
        let time = request.compositionTime
        var placed: [CMPersistentTrackID: CIImage] = [:]
        for trackID in group.tracks(at: time) {
            guard let pixelBuffer = request.sourceFrame(byTrackID: trackID) else { continue }
            var image = CIImage(cvPixelBuffer: pixelBuffer)
            if let work = instruction.layerWork[trackID]?.first(where: { $0.range.containsTime(time) }) {
                image = work.apply(to: image, at: time, renderSize: group.canvasSize)
            }
            if let geometry = geometry(for: trackID, in: instruction) {
                image = geometry.place(image, at: time, renderSize: group.canvasSize)
            }
            if let layout = instruction.layout(for: trackID, at: time) {
                image = layout.draw(image, frameHeight: group.canvasSize.height)
            }
            placed[trackID] = image
        }
        return group.draw(placed, at: time, renderSize: renderSize, transparent: instruction.isTransparent)
    }

    // MARK: - Layer geometry

    private func geometry(
        for trackID: CMPersistentTrackID,
        in instruction: KadrVideoCompositionInstruction
    ) -> LayerGeometry? {
        instruction.geometry(for: trackID)
    }
}

/// Custom `AVMutableVideoCompositionInstruction` subclass that carries the active
/// ``MultiInputCompositor`` for the `KadrVideoCompositor` to read in `startRequest`.
///
/// Subclassing the instruction (rather than using a global / static reference on the
/// compositor class) means concurrent multi-track exports remain isolated and the
/// instruction's lifetime is bounded by the export session.
internal final class KadrVideoCompositionInstruction: AVMutableVideoCompositionInstruction, @unchecked Sendable {

    var multiInputCompositor: (any MultiInputCompositor)?

    /// Optional time window (in composition time) during which the user-supplied
    /// compositor is active. When `nil`, the compositor runs for the full composition.
    /// When set, frames whose `compositionTime` falls outside the window are rendered
    /// via the default `AlphaCompositeBlender` instead. Added in v0.7.
    var compositorWindow: CMTimeRange?

    /// Per-track span of composition time that has media. Frames outside a track's
    /// span are left out of the compositor's inputs, so a track that ends early stops
    /// contributing instead of repeating its last frame. Tracks without an entry are
    /// always included.
    var contentRanges: [CMPersistentTrackID: CMTimeRange] = [:]

    /// Per-track filters and compositors to run on a clip's frames before they're
    /// placed, by the composition time each clip occupies. Added in 1.5.
    var layerWork: [CMPersistentTrackID: [LayerWork]] = [:]

    /// Effects on a Track, by the composition track its clips are on, and on the whole
    /// video. Added in 1.5.
    var trackEffects: [CMPersistentTrackID: GroupEffects] = [:]
    var videoEffects: GroupEffects?

    /// Overlays drawn by code, last, in the order they were added. Added in 1.5.
    var overlays: [PreparedOverlay] = []

    /// The track Core Animation renders the built-in overlays on, in an export that has
    /// any. Drawn last, over `overlays`, and never given to the video's compositor.
    var overlayTrackID: CMPersistentTrackID?

    /// Whether the video is exported with an alpha channel: where nothing is drawn
    /// stays clear, under transitions and effects too, instead of black. Added in 1.6.
    var isTransparent = false

    /// Blend modes of the clips drawn on each track, by the composition time they
    /// play. A track without an entry draws over the layers below. Added in 1.6.
    var blendModes: [CMPersistentTrackID: [BlendSpan]] = [:]

    func blendMode(for trackID: CMPersistentTrackID, at time: CMTime) -> BlendMode? {
        blendModes[trackID]?.first { $0.range.containsTime(time) }?.mode
    }

    /// How the clips on each track are laid out, by the composition time they play:
    /// the region they're in on the canvas, and whether they're fitted. A track
    /// without an entry fills the frame. Added in 1.6.
    var layouts: [CMPersistentTrackID: [LayoutSpan]] = [:]
    /// Where the video's crop starts on the canvas, from the top left: what a region
    /// moves by on a track drawn straight onto the cropped frame.
    var cropOffset: CGPoint = .zero

    func layout(for trackID: CMPersistentTrackID, at time: CMTime) -> LayoutSpan? {
        layouts[trackID]?.first { $0.range.containsTime(time) }
    }

    /// The custom transition this instruction draws, if it's one. Added in 1.5.
    var customTransition: CustomTransitionWork?

    /// Runs of clips with transitions on the multi-track route, each drawn as one layer
    /// from its two tracks. Added in 1.5.
    var transitionGroups: [TransitionGroup] = []

    /// The tracks the clips are on, in the order they're composited: later on top.
    /// Set via ``setRequiredSourceTrackIDs(_:)``.
    private(set) var clipTrackIDs: [CMPersistentTrackID] = []

    /// Override to declare we always composite — never pass a single source track
    /// through unmodified. The base class's property is read-only; override is the
    /// supported way to express this.
    override var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }

    /// Frames change even where the source frames don't: a ``RenderableClip`` or a
    /// SwiftUI view is drawn over a still placeholder, and effects, overlays and
    /// keyframes move over stills. Without this AVFoundation reuses the first frame it
    /// composed for as long as the source frames stay the same.
    override var containsTweening: Bool { true }

    /// Override to expose the stored required-track-IDs to AVFoundation. AVFoundation
    /// uses this list to schedule which source frames it must decode and pass into
    /// `AVAsynchronousVideoCompositionRequest`.
    override var requiredSourceTrackIDs: [NSValue] {
        (clipTrackIDs + (overlayTrackID.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }

    func setRequiredSourceTrackIDs(_ trackIDs: [CMPersistentTrackID]) {
        clipTrackIDs = trackIDs
    }

    // MARK: - Layer geometry

    private let geometryLock = NSLock()
    private var geometryStore: [CMPersistentTrackID: LayerGeometry?] = [:]

    /// Geometry read from a track's layer instruction, once per instruction. Held
    /// here rather than on the compositor, so it lives and dies with the instruction:
    /// a compositor that outlives one video composition can't read another's.
    func geometry(for trackID: CMPersistentTrackID) -> LayerGeometry? {
        geometryLock.withLock {
            if let cached = geometryStore[trackID] { return cached }
            let geometry = layerInstructions.first { $0.trackID == trackID }.map(LayerGeometry.init)
            geometryStore[trackID] = geometry
            return geometry
        }
    }
}

/// Where a clip is laid out, over the composition time it plays: the part of the
/// frame it's placed in, and whether it fills it or is fitted into it.
struct LayoutSpan: Sendable {
    let range: CMTimeRange
    /// In pixels of the canvas, the preset's frame before the video's crop, from the
    /// top left. The whole canvas for a clip that's only fitted.
    let rect: CGRect
    /// What's drawn around the clip when it's fitted, or `nil` when it fills `rect`.
    var fit: FitBackground?

    /// `image`, placed on a frame `frameHeight` tall whose top left is at `offset` on
    /// the canvas, cut to the region, over its fitted background if it has one.
    func draw(_ image: CIImage, frameHeight: CGFloat, offset: CGPoint = .zero) -> CIImage {
        let local = rect.offsetBy(dx: -offset.x, dy: -offset.y)
        let frame = CGRect(x: local.minX, y: frameHeight - local.maxY, width: local.width, height: local.height)
        return fit?.draw(image, in: frame) ?? image.cropped(to: frame)
    }
}

/// A clip's blend mode over the composition time it plays.
struct BlendSpan: Sendable {
    let range: CMTimeRange
    let mode: BlendMode

    /// Whether `mode` needs the compositor: anything but drawing over.
    static func blends(_ mode: BlendMode?) -> Bool {
        mode != nil && mode != .normal
    }
}
