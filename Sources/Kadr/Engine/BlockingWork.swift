import Foundation

/// Runs synchronous, blocking work, such as an `AVAssetReader` loop of
/// `copyNextSampleBuffer()`, on a thread of its own.
///
/// Blocking calls must not run on Swift's cooperative pool: it has one thread per
/// core, and once each is stuck waiting on a decoder, the async work that would let
/// the decoder finish never gets a thread. Nor should they sit on dispatch worker
/// threads, which are capped at 64 for the process: kadr's own export pumps and
/// AVFoundation's internals need those. A plain `Thread` is outside both, so a
/// read that blocks holds up only itself.
enum BlockingWork {

    /// Whether the task that started some blocking work was cancelled. Check it
    /// between iterations of the work's loop.
    final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool { lock.withLock { cancelled } }

        fileprivate func cancel() { lock.withLock { cancelled = true } }

        /// Throws `CancellationError` once cancelled.
        func check() throws {
            if isCancelled { throw CancellationError() }
        }
    }

    /// Runs `work` on a new thread and returns its result. If the calling task is
    /// cancelled, `work` sees it through its ``Cancellation``.
    static func run<T: Sendable>(
        _ name: String,
        _ work: @escaping @Sendable (Cancellation) throws -> T
    ) async throws -> T {
        let cancellation = Cancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, Error>) in
                let thread = Thread {
                    done.resume(with: Result { try work(cancellation) })
                }
                thread.name = "com.kadr.\(name)"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
}
