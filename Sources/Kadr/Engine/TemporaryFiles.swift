import AVFoundation
import ObjectiveC

/// Files a build writes for its composition to read, deleted when the composition
/// is released: after the export, preview or thumbnail request that used it.
///
/// An ``ImageClip`` is encoded to a movie and inserted from it. That movie used to be
/// deleted as soon as it was inserted, before the composition was rendered, which
/// worked only because the asset already had the file open.
final class TemporaryFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []

    var urls: [URL] { lock.withLock { _urls } }

    func add(_ url: URL) { lock.withLock { _urls.append(url) } }

    deinit {
        for url in _urls { try? FileManager.default.removeItem(at: url) }
    }

    /// The files of the build running in this task, if one is.
    @TaskLocal static var current: TemporaryFiles?

    nonisolated(unsafe) private static let key = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)

    /// Keeps these files until `composition` is released.
    func attach(to composition: AVComposition) {
        objc_setAssociatedObject(composition, Self.key, self, .OBJC_ASSOCIATION_RETAIN)
    }

    /// The files kept for `composition`.
    static func attached(to composition: AVComposition) -> TemporaryFiles? {
        objc_getAssociatedObject(composition, key) as? TemporaryFiles
    }
}
