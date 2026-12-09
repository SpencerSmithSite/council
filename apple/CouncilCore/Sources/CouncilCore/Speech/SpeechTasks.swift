// Waiting for a line's audio without being stuck waiting for it.

import Foundation
import Synchronization

/// Awaits `task`, but gives up at once if the caller is cancelled, leaving
/// `task` to finish (an engine keeps it, since the line is often asked for
/// again straight away, as when reading resumes).
func awaitCancellable<Value: Sendable>(_ task: Task<Value, any Error>) async throws -> Value {
    let once = ResumeOnce<Value>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, any Error>) in
            once.set(continuation)
            Task { once.resume(with: await task.result) }
        }
    } onCancel: {
        once.resume(with: .failure(CancellationError()))
    }
}

/// Resumes a continuation once, with whichever comes first: the result or
/// the caller's cancellation, which may come before the continuation exists.
final class ResumeOnce<Value: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Value, any Error>?
        var result: Result<Value, any Error>?
        var done = false
    }

    private let state = Mutex(State())

    func set(_ continuation: CheckedContinuation<Value, any Error>) {
        let result = state.withLock { state -> Result<Value, any Error>? in
            if let result = state.result {
                state.result = nil
                state.done = true
                return result
            }
            state.continuation = continuation
            return nil
        }
        if let result { continuation.resume(with: result) }
    }

    func resume(with result: Result<Value, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<Value, any Error>? in
            guard !state.done else { return nil }
            if let continuation = state.continuation {
                state.continuation = nil
                state.done = true
                return continuation
            }
            if state.result == nil { state.result = result }
            return nil
        }
        continuation?.resume(with: result)
    }
}
