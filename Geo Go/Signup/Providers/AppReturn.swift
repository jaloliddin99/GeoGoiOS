#if DEBUG
import UIKit

/// A provider whose library has to see the addresses that open the app.
@MainActor
protocol OpensAddresses {
    func open(_ url: URL) -> Bool
}

/// Waits while the passenger is in the app of a provider, until that opens this app again with an answer.
@MainActor
final class AppReturn {
    static let shared = AppReturn()

    private struct Waiting {
        let id: UUID
        let address: ReturnAddress
        let continuation: CheckedContinuation<ReturnAddress.Answer?, Error>
        let watch: Task<Void, Error>
    }

    /// The answer arrives at about the same moment as the app comes to the front, in no fixed order.
    private static let grace: Duration = .seconds(1)
    private var waiting: Waiting?

    /// True if `url` is the answer that someone waits for.
    func take(_ url: URL) -> Bool {
        guard let waiting, let answer = waiting.address.read(url) else { return false }
        end(waiting.id, .success(answer))
        return true
    }

    /// The answer at `address` after `link` has opened another app; nil when no app takes it. Coming back without an
    /// answer counts as a change of mind.
    func answer(at address: ReturnAddress, after link: URL) async throws -> ReturnAddress.Answer? {
        if let waiting { end(waiting.id, .failure(SignupCancelled())) }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let watch = Task {
                    await self.next(UIApplication.didEnterBackgroundNotification)
                    await self.next(UIApplication.didBecomeActiveNotification)
                    try await Task.sleep(for: Self.grace)
                    self.end(id, .failure(SignupCancelled()))
                }
                waiting = Waiting(id: id, address: address, continuation: continuation, watch: watch)
                Task {
                    let isApp = await UIApplication.shared.open(link, options: Self.options(link))
                    if !isApp { self.end(id, .success(nil)) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.end(id, .failure(CancellationError())) }
        }
    }

    /// Without this a link to t.me would open the browser when there is no Telegram.
    private static func options(_ link: URL) -> [UIApplication.OpenExternalURLOptionsKey: Any] {
        link.scheme == "https" ? [.universalLinksOnly: true] : [:]
    }

    private func next(_ name: Notification.Name) async {
        for await _ in NotificationCenter.default.notifications(named: name) { return }
    }

    /// Does nothing when the wait `id` is already over.
    private func end(_ id: UUID, _ result: Result<ReturnAddress.Answer?, Error>) {
        guard let ended = waiting, ended.id == id else { return }
        waiting = nil
        ended.watch.cancel()
        ended.continuation.resume(with: result)
    }
}
#endif
