import Foundation

/// The time `SipUserAgent` lives by, so that tests can move it by hand.
@MainActor
protocol SipClock: AnyObject {
    /// Seconds that only ever go up; `ProcessInfo.processInfo.systemUptime` outside tests.
    var now: TimeInterval { get }
    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> SipTimer
}

/// Runs its action at most once, and never after `cancel()`.
@MainActor
final class SipTimer {
    private var action: (@MainActor () -> Void)?

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    func fire() {
        let action = self.action
        self.action = nil
        action?()
    }

    func cancel() {
        action = nil
    }
}

@MainActor
final class SystemSipClock: SipClock {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> SipTimer {
        let timer = SipTimer(action)
        sipOnMain(after: seconds) { timer.fire() }
        return timer
    }
}

/// For callbacks that arrive on a library's own queue. A dispatch, not a `Task`: it keeps their order.
func sipOnMain(_ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { work() }
    }
}

private func sipOnMain(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        MainActor.assumeIsolated { work() }
    }
}

/// Something that happens once, and one task that waits for it. The continuation is resumed exactly
/// once, because the result, the time limit and cancellation all pass through `finish` on the main actor.
@MainActor
final class SipSignal<Value> {
    private var isDone = false
    private var value: Value?
    private var waiting: CheckedContinuation<Value?, Never>?
    private var limit: SipTimer?

    /// Nil means "it will not happen". Only the first call counts.
    func complete(_ value: Value?) {
        guard !isDone else { return }
        isDone = true
        self.value = value
        finish(value)
    }

    /// Nil when the time is up, the task is cancelled or the thing will not happen.
    func wait(_ seconds: TimeInterval? = nil, on clock: SipClock) async -> Value? {
        if isDone { return value }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
                if isDone || Task.isCancelled || waiting != nil {
                    continuation.resume(returning: value)
                    return
                }
                waiting = continuation
                if let seconds {
                    limit = clock.after(seconds) { [weak self] in self?.finish(nil) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(nil) }
        }
    }

    private func finish(_ value: Value?) {
        limit?.cancel()
        limit = nil
        let waiting = self.waiting
        self.waiting = nil
        waiting?.resume(returning: value)
    }
}
