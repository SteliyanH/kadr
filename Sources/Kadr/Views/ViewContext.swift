import CoreGraphics
import CoreImage
import Foundation
import SwiftUI

/// What a ``ViewClip`` or ``ViewOverlay`` knows about the frame it's drawing: pass it
/// to your view to animate it by time.
///
/// ```swift
/// ViewClip(duration: 4) { context in
///     ProgressView(value: context.progress)
///         .padding(80)
/// }
/// ```
///
/// The view is drawn once per frame of the video, so anything that changes with
/// `time` or `progress` moves. SwiftUI's own animations don't run between frames:
/// drive the view from the context instead. Added in 1.6.
public struct ViewContext: Sendable, Equatable {
    /// Seconds since the clip or overlay started.
    public let time: TimeInterval
    /// How long the clip or overlay plays, in seconds.
    public let duration: TimeInterval
    /// Which frame this is, counted from `0` at the start.
    public let frame: Int
    /// The size the view is drawn at, in pixels. The view is drawn at a scale of `1`,
    /// so a point is a pixel.
    public let size: CGSize

    public init(time: TimeInterval, duration: TimeInterval, frame: Int, size: CGSize) {
        self.time = time
        self.duration = duration
        self.frame = frame
        self.size = size
    }

    /// How far through it is, from `0` at the start to `1` at the end.
    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(time / duration, 0), 1)
    }
}

/// Draws a SwiftUI view into Core Image frames, once per video frame.
///
/// `ImageRenderer` belongs to the main actor, and the compositor asks for frames on
/// its own threads, so each frame is drawn on the main thread. Export, preview and
/// thumbnails are all awaited, which leaves the main thread free to do it; code that
/// blocks the main thread until an export finishes would wait forever.
final class ViewFrameRenderer: @unchecked Sendable {
    private let content: @MainActor @Sendable (ViewContext) -> AnyView
    private let frameRate: Double

    private let lock = NSLock()
    private var cached: (frame: Int, image: CIImage)?

    init(frameRate: Int, content: @escaping @MainActor @Sendable (ViewContext) -> AnyView) {
        self.frameRate = Double(max(frameRate, 1))
        self.content = content
    }

    /// The view at `seconds` into a clip or overlay `duration` seconds long, laid out
    /// at `size`, or at its own size for `nil`. Times inside one frame draw that frame,
    /// once.
    func image(at seconds: Double, duration: Double, size: CGSize?) -> CIImage {
        let frame = max(Int((seconds * frameRate + 1e-6).rounded(.down)), 0)
        if let cached = lock.withLock({ cached }), cached.frame == frame { return cached.image }
        let context = ViewContext(
            time: Double(frame) / frameRate, duration: duration, frame: frame, size: size ?? .zero
        )
        let image = Self.onMain { [content] in Self.render(content(context), size: size) }
        lock.withLock { cached = (frame, image) }
        return image
    }

    @MainActor
    private static func render(_ view: AnyView, size: CGSize?) -> CIImage {
        let laidOut: AnyView = size.map { AnyView(view.frame(width: $0.width, height: $0.height)) } ?? view
        let renderer = ImageRenderer(content: laidOut)
        renderer.scale = 1
        renderer.isOpaque = false
        if let size { renderer.proposedSize = ProposedViewSize(size) }
        guard let cgImage = renderer.cgImage else {
            return CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: size ?? CGSize(width: 2, height: 2)))
        }
        return CIImage(cgImage: cgImage)
    }

    private static func onMain<T: Sendable>(_ work: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }
}
