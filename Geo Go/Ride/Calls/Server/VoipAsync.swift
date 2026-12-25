import Foundation

/// The time sources of the call code in one place, so that tests can drive them by hand.
struct VoipClock {
    /// Monotonic, and unlike `systemUptime` it keeps counting while the phone sleeps: a session that
    /// lapsed with the phone in a pocket must look lapsed.
    var elapsedMs: () -> Int64
    /// The phone's own date, which may be wrong; used only when the server's is not known.
    var wallMs: () -> Int64
    /// Throws when the task is cancelled.
    var sleep: @MainActor (_ milliseconds: Int64) async throws -> Void

    static let live = VoipClock(
        elapsedMs: { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000) },
        wallMs: { Int64(Date().timeIntervalSince1970 * 1000) },
        sleep: { milliseconds in
            try await Task.sleep(nanoseconds: UInt64(max(milliseconds, 0)) * 1_000_000)
        }
    )
}

/// One value handed to one waiter. Whoever finishes first wins (a reply, a timeout, a lost
/// connection or a cancellation) and the rest are ignored, so the continuation resumes exactly once.
@MainActor
final class OneShot<Value> {
    private var isFinished = false
    private var early: Value?
    private var continuation: CheckedContinuation<Value, Never>?

    func finish(_ value: Value) {
        guard !isFinished else { return }
        isFinished = true
        if let waiting = continuation {
            continuation = nil
            waiting.resume(returning: value)
        } else {
            early = value
        }
    }

    /// Call at most once.
    func wait(ifCancelled fallback: Value) async -> Value {
        if let early { return early }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { self.continuation = $0 }
        } onCancel: {
            // Hops to the main actor, so it always runs after the continuation has been stored.
            Task { @MainActor in self.finish(fallback) }
        }
    }
}

/// Lets one caller at a time through, in order. Being on the main actor is not enough for that:
/// other work runs there at every `await`.
@MainActor
final class AsyncLock {
    private var isLocked = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func withLock<Value>(_ body: @MainActor () async throws -> Value) async rethrows -> Value {
        if isLocked {
            // The lock is passed on directly, so `isLocked` stays true in between.
            await withCheckedContinuation { self.waiting.append($0) }
        } else {
            isLocked = true
        }
        defer { unlock() }
        return try await body()
    }

    private func unlock() {
        if waiting.isEmpty {
            isLocked = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// The result of `work`, or nil after `milliseconds` or when the caller is cancelled. Does not wait
/// for `work` to notice that it was cancelled, so the limit holds whatever `work` does.
@MainActor
func firstWithin<Value>(
    _ milliseconds: Int64, clock: VoipClock, _ work: @escaping @MainActor () async -> Value
) async -> Value? {
    let outcome = OneShot<Value?>()
    let working = Task { @MainActor in
        let value = await work()
        outcome.finish(value)
    }
    let timer = Task { @MainActor in
        do { try await clock.sleep(milliseconds) } catch { return }
        outcome.finish(nil)
    }
    let result = await outcome.wait(ifCancelled: nil)
    working.cancel()
    timer.cancel()
    return result
}
