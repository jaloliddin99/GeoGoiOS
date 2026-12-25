#if DEBUG
import Combine
import Foundation

/// What a pass opens and extends; `VoipCalls` in the app.
@MainActor
protocol PilotAccount: AnyObject {
    /// Until the session runs out; 0 without one.
    var sessionLeftMs: Int64 { get }
    var isInCall: Bool { get }
    func signIn(pass: String) async -> Bool
    func extend(pass: String) async -> Bool
}

/// Keeps the app signed in to the test server while there is an order (guide R6.7): it signs in, makes
/// the session longer ahead of its end and signs in again after a restart, all by itself.
@MainActor
final class PilotSignIn: ObservableObject {
    enum State: Equatable {
        case noOrder, signingIn
        /// The driver's app has to log in too.
        case waitingForPeer
        case signedIn(untilMs: Int64)
        /// `willRetry`: it goes on trying by itself, so this may still turn into a session.
        case failed(PilotLogin.Failure, willRetry: Bool = false)

        /// Nothing more comes of it without a tap or an order.
        var isSettled: Bool {
            switch self {
            case .signedIn: return true
            case .failed(_, let willRetry): return !willRetry
            case .noOrder, .signingIn, .waitingForPeer: return false
            }
        }
    }

    /// The guide's choice.
    private static let renewAheadMs: Int64 = 180_000
    private static let lookAgainMs: Int64 = 1_000
    private static let retryMs: Int64 = 10_000
    private static let quickRetryMs: Int64 = 2_000
    private static let quickRetries = 6
    private static let followEveryMs: Int64 = 1_000
    private static let prepareEveryMs: Int64 = 60_000
    private static let extensionAttempts = 3
    private static let callWaitMs: Int64 = 40_000

    @Published private(set) var state = State.noOrder

    private let login: PilotLogin
    private let account: PilotAccount
    private let clock: VoipClock
    /// The order to call about, or nil.
    private let order: () -> Int64?

    private var watch: Task<Void, Never>?
    private var keeper: Task<Void, Never>?
    private var isTapped = false
    /// The server refused, so it is not asked again before a tap.
    private var isStopped = false
    private var aheadMs = PilotSignIn.renewAheadMs
    private var failedExtensions = 0
    /// Attempts in a row that did not get as far as a session.
    private var misses = 0
    /// After a failure, on `clock.elapsedMs`. A tap does not wait for it.
    private var notBeforeMs: Int64 = 0

    init(login: PilotLogin, account: PilotAccount, clock: VoipClock, order: @escaping () -> Int64?) {
        self.login = login
        self.account = account
        self.clock = clock
        self.order = order
    }

    /// Follows the passenger's orders until `stop`. Again does nothing.
    func start() {
        guard watch == nil else { return }
        watch = Task { @MainActor in await self.followOrders() }
    }

    /// Signs in or renews now: after a failure, or ahead of time.
    func signInNow() { isTapped = true }

    /// For a tap on a call button without a session: tries again and waits for the outcome.
    func signInForCall() async {
        switch state {
        case .failed, .signedIn:
            state = .signingIn
            signInNow()
        case .noOrder, .signingIn, .waitingForPeer:
            break
        }
        // The driver's app may need a little longer, just after the order was accepted.
        let limitMs = clock.elapsedMs() + Self.callWaitMs
        while !state.isSettled, clock.elapsedMs() < limitMs {
            do { try await clock.sleep(200) } catch { return }
        }
    }

    /// For logout: nothing of this passenger is left here. Followed again from the next login on.
    func stop() {
        watch?.cancel()
        watch = nil
        keeper?.cancel()
        keeper = nil
        state = .noOrder
    }

    private func followOrders() async {
        var followed = order()
        follow(followed)
        while true {
            do { try await clock.sleep(Self.followEveryMs) } catch { return }
            let now = order()
            guard now != followed else { continue }
            followed = now
            follow(now)
        }
    }

    private func follow(_ orderId: Int64?) {
        keeper?.cancel()
        if let orderId {
            keeper = Task { @MainActor in await self.keepSignedIn(orderId: orderId) }
        } else {
            state = .noOrder
            keeper = Task { @MainActor in await self.keepPrepared() }
        }
    }

    private func keepPrepared() async {
        while !Task.isCancelled {
            await login.prepare()
            do { try await clock.sleep(Self.prepareEveryMs) } catch { return }
        }
    }

    /// One order's sign-ins, one after the other, until cancelled.
    func keepSignedIn(orderId: Int64) async {
        isStopped = false
        isTapped = false
        aheadMs = Self.renewAheadMs
        failedExtensions = 0
        misses = 0
        notBeforeMs = 0
        state = account.sessionLeftMs > 0 ? .signedIn(untilMs: clock.wallMs() + account.sessionLeftMs) : .signingIn
        while await isNextTurn() {
            state = .signingIn
            do {
                let pass = try await login.run(orderId: orderId) { self.state = .waitingForPeer }
                guard !Task.isCancelled else { return }
                await use(pass)
            } catch {
                guard !Task.isCancelled else { return }
                let failure = error as? PilotLogin.Failure ?? PilotLogin.Failure()
                callLog("test login: \(failure.place) (HTTP \(failure.status ?? 0), \(failure.code ?? "no answer"))")
                misses += 1
                let pause = pauseMs(after: failure)
                isStopped = pause == nil
                notBeforeMs = clock.elapsedMs() + (pause ?? 0)
                state = .failed(failure, willRetry: pause != nil && failure.code != PilotLogin.closed)
            }
        }
    }

    /// Until the next attempt; nil when the server refused, so that it is not asked again before a tap.
    private func pauseMs(after failure: PilotLogin.Failure) -> Int64? {
        // Only asked whether it is open, so that is asked again.
        if failure.code == PilotLogin.closed { return Self.retryMs }
        let isQuick = misses <= Self.quickRetries
        if failure.status == nil { return isQuick ? Self.quickRetryMs : Self.retryMs }
        // The server hears of an accepted order some seconds after this app does.
        return failure.code == PilotLogin.orderDenied && isQuick ? Self.quickRetryMs : nil
    }

    /// Returns once it is time; false when cancelled. Looks again and again, since a session can end early.
    private func isNextTurn() async -> Bool {
        while !Task.isCancelled {
            if isTapped || (!isStopped && waitMs() <= 0) {
                if isTapped { misses = 0 }
                isTapped = false
                isStopped = false
                return true
            }
            do { try await clock.sleep(Self.lookAgainMs) } catch { return false }
        }
        return false
    }

    private func waitMs() -> Int64 {
        let pauseMs = notBeforeMs - clock.elapsedMs()
        if account.sessionLeftMs > 0 { return max(account.sessionLeftMs - aheadMs, pauseMs) }
        if account.isInCall { return Self.lookAgainMs }
        // After a restart too: the server replaces the session that the app had before.
        return pauseMs
    }

    private func use(_ pass: String) async {
        misses = 0
        let isExtension = account.sessionLeftMs > 0
        let isDone = await (isExtension ? account.extend(pass: pass) : account.signIn(pass: pass))
        let left = account.sessionLeftMs
        let endsAtMs = clock.wallMs() + left
        guard !Task.isCancelled else { return }
        isStopped = !isExtension && left == 0
        failedExtensions = isDone || !isExtension ? 0 : failedExtensions + 1
        // Neither a refused session nor one cut short by the server's window is renewed over and over.
        let isLast = failedExtensions >= Self.extensionAttempts || (isDone && left <= 2 * Self.renewAheadMs)
        aheadMs = isLast ? 0 : Self.renewAheadMs
        if !isDone { notBeforeMs = clock.elapsedMs() + Self.retryMs }
        state = isDone
            ? .signedIn(untilMs: endsAtMs)
            : .failed(PilotLogin.Failure(status: 200, code: "SIGN_IN_FAILED", place: "session"))
    }
}
#endif
