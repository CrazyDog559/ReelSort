import Foundation

/// Runs slow, synchronous framework calls away from Swift's async threads.
///
/// Vision waits on work that itself needs those threads, so calling it from enough tasks at once freezes everything.
enum BlockingWork {
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "ReelSort analysis"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    static func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.addOperation { done.resume(with: autoreleasepool { Result(catching: work) }) }
        }
    }
}
