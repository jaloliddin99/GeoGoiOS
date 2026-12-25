import Combine
import Foundation

/// Calls with the driver of the order, through the app. `CallController` turns `call` into what the call screen shows;
/// the buttons come in through `InAppCalls`.
///
/// While an order has a driver, the phone is registered with the server so that the driver can call (`standBy`). A call
/// to this phone rings only after the server has confirmed it (`checkOffered`).
@MainActor
final class VoipCalls: VoipCalling {
    private static let turnedAwayStatuses: Set<Int> = [401, 403, 404, 405]
    private static let registerTimeoutMs: Int64 = 12_000
    private static let unregisterTimeoutMs: Int64 = 3_000
    private static let releaseAfterMs: Int64 = 10_000
    private static let retryMs: Int64 = 20_000
    private static let offeredRetries = 3
    private static let offeredRetryMs: Int64 = 500
    private static let settleAfterMs: [Int64] = [1_000, 2_000, 5_000, 10_000]

    private let sip: SipClient
    private let api: VoipApi
    private let sessions: VoipSession
    private let clock: VoipClock
    private let isMicrophoneAllowed: () -> Bool
    /// The order that is going on, or 0.
    private let currentOrder: () -> Int64

    /// Signs in to the test server when the driver is called without a session.
    var signInForCall: (() async -> Void)?

    /// One call is being started.
    private var isStarting = false
    /// Held by whoever opens a session or registers and unregisters.
    private let account = AsyncLock()
    /// The driver can call: the registration is kept without a call too.
    private var isStanding = false
    private var standing: Task<Void, Never>?
    private var standingBy: AnyCancellable?
    /// Counts the sign-ins, each of which makes `standBy` start again.
    private let signIns = CurrentValueSubject<Int, Never>(0)
    private var registeredWith: VoipSession.Credential?
    private var release: Task<Void, Never>?
    private var offers: AnyCancellable?
    /// The server said that calls are not for this passenger; asked again after the next sign-in.
    private var isTurnedAway = false

    init(sip: SipClient, api: VoipApi, sessions: VoipSession, clock: VoipClock,
         isMicrophoneAllowed: @escaping () -> Bool, currentOrder: @escaping () -> Int64) {
        self.sip = sip
        self.api = api
        self.sessions = sessions
        self.clock = clock
        self.isMicrophoneAllowed = isMicrophoneAllowed
        self.currentOrder = currentOrder
        offers = sip.call.sink { [weak self] call in
            guard case .offered(let callId) = call else { return }
            Task { @MainActor in await self?.checkOffered(callId) }
        }
    }

    var call: CurrentValueSubject<SipCall, Never> { sip.call }

    private var canOpenSession: Bool { sessions.canSignIn && !isTurnedAway }

    /// Lets the driver call for as long as `isAllowed` says so. Only the first call counts.
    func standBy(_ isAllowed: AnyPublisher<Bool, Never>) {
        guard standingBy == nil else { return }
        standingBy = isAllowed.removeDuplicates().combineLatest(signIns).sink { [weak self] isAllowed, _ in
            guard let self else { return }
            self.standing?.cancel()
            self.standing = Task { @MainActor in
                if isAllowed { await self.stayReachable() }
                guard !Task.isCancelled else { return }
                self.isStanding = false
                self.releaseWhenIdle()
            }
        }
    }

    // MARK: - Signing in to the test server

    var sessionLeftMs: Int64 { sessions.current?.leftMs ?? 0 }

    var isInCall: Bool { sip.call.value.isActive }

    /// Opens a session with a one-time pass. True once the phone is registered too.
    func signIn(pass: String) async -> Bool {
        let isReady = await account.withLock { () async -> Bool in
            guard !sip.call.value.isActive else { return false }
            isTurnedAway = false
            sessions.use(pass: pass)
            do {
                return await ensureRegistered(try await session())
            } catch {
                _ = isFinal(error)
                return false
            }
        }
        if isReady { signIns.send(signIns.value + 1) }
        return isReady
    }

    /// Makes the session last longer with a one-time pass; a call goes on undisturbed.
    func extend(pass: String) async -> Bool {
        guard let credential = sessions.current else { return false }
        do {
            try await sessions.extend(credential, pass: pass)
            callLog("session extended")
            return true
        } catch {
            callLog("session not extended (\(Self.describe(error)))")
            return false
        }
    }

    // MARK: - Reachable during the order

    /// Returns when cancelled, or when there is no point in going on for this order.
    private func stayReachable() async {
        var failures = 0
        while canOpenSession {
            await wait(for: sip.call) { !$0.isActive }
            guard !Task.isCancelled else { return }
            do {
                let held = try await account.withLock { () async throws -> VoipSession.Credential? in
                    guard !Task.isCancelled, !sip.call.value.isActive else { return nil }
                    let credential = try await session()
                    if credential.incoming { _ = await ensureRegistered(credential) }
                    return credential
                }
                guard !Task.isCancelled else { return }
                guard let credential = held else { continue }
                guard credential.incoming else { return }
                isStanding = true
                if sip.registration.value == .registered { failures = 0 }
                // At least a while, so that very short sessions are not opened in a loop.
                let isRefused = await firstWithin(max(credential.usableMs, Self.retryMs), clock: clock) { () async -> Bool in
                    await self.wait(for: self.sip.registration) { $0 == .failed }
                    return true
                }
                guard !Task.isCancelled else { return }
                guard isRefused == true else { continue }
                callLog("registration refused")
                credential.isSpent = true
            } catch {
                if isFinal(error) { return }
            }
            do { try await clock.sleep(Self.retryMs << Int64(min(failures, 4))) } catch { return }
            failures += 1
        }
    }

    // MARK: - Calling the driver

    func callDriver(orderId: Int64) async -> CallStart {
        guard !isStarting else { return .refused(.callInProgress) }
        isStarting = true
        if sessionLeftMs == 0 { await signInForCall?() }
        let result = await account.withLock { await place(orderId) }
        isStarting = false
        releaseWhenIdle()
        if case .refused(let reason) = result { callLog("call not started (\(reason))") }
        return result
    }

    private func place(_ orderId: Int64) async -> CallStart {
        guard !Task.isCancelled else { return .refused(.failed) }
        guard canOpenSession else { return .refused(.unavailable) }
        guard !sip.call.value.isActive else { return .refused(.callInProgress) }
        // Before anything is sent: a refusal on the phone must not cost a call on the server.
        guard isMicrophoneAllowed() else { return .refused(.microphoneDenied) }

        var sessionRefusal: CallRefusal?
        let starter = CallIntentStarter(
            clock: clock,
            bearer: { forceNew in
                if forceNew { self.sessions.current?.isSpent = true }
                do {
                    let credential = try await self.session()
                    guard credential.appToApp else {
                        sessionRefusal = .unavailable
                        return nil
                    }
                    return await self.ensureRegistered(credential) ? credential.accessToken : nil
                } catch {
                    if self.isFinal(error) { sessionRefusal = self.isTurnedAway ? .unavailable : .callInProgress }
                    return nil
                }
            },
            post: { token, key, fields in
                try await self.api.post(self.api.endpoints.callIntents, fields, bearer: token, key: key)
            }
        )
        switch await starter.start(orderId: orderId) {
        case .refused(let reason):
            return .refused(sessionRefusal ?? reason)
        case .ready(let intent):
            // Hung up or logged out while the server was answering: no INVITE then. What it allowed runs out unused.
            guard !Task.isCancelled, registeredWith != nil else { return .refused(.failed) }
            sip.invite(callId: intent.callId, sipUri: intent.sipUri)
            // The driver called in the meantime, and nothing was sent for this one.
            if let active = sip.call.value.activeCallId, active != intent.callId { return .refused(.callInProgress) }
            return .ready(callId: intent.callId)
        }
    }

    // MARK: - Session and registration

    /// The session in use, or a new one in its place once it is about to run out. Only without a call: replacing a
    /// session under one would end it.
    private func session() async throws -> VoipSession.Credential {
        if let held = sessions.current {
            if held.usableMs > 0 { return held }
            await dropSip()
            await sessions.close(held)
        }
        return try await sessions.open()
    }

    /// Whether asking again makes no sense: not this passenger, no such service yet, a sign-in that was not accepted (a
    /// pass is good for one), or a server still busy with an earlier call.
    private func isFinal(_ error: Error) -> Bool {
        callLog("no session (\(Self.describe(error)))")
        let refusal = error as? VoipSession.Unavailable
        if Self.turnedAwayStatuses.contains(refusal?.status ?? 0) || VoipContract.isClosed(refusal?.code) { isTurnedAway = true }
        return isTurnedAway || VoipContract.isCleaningUp(refusal?.code)
    }

    private static func describe(_ error: Error) -> String {
        guard let refusal = error as? VoipSession.Unavailable else { return "failed" }
        return "HTTP \(refusal.status ?? 0), \(refusal.code ?? "-")"
    }

    private func ensureRegistered(_ credential: VoipSession.Credential) async -> Bool {
        if registeredWith === credential, sip.registration.value == .registered { return true }
        registeredWith = credential   // before the result is known: the client goes on trying
        let sip = sip
        return await firstWithin(Self.registerTimeoutMs, clock: clock) { await sip.register(credential.sip) } == true
    }

    private func dropSip() async {
        registeredWith = nil
        sip.hangUp()
        let (sip, clock) = (sip, clock)
        // In a task of its own: half an unregistering would leave the phone on the server.
        await Task { @MainActor in
            _ = await firstWithin(Self.unregisterTimeoutMs, clock: clock) { await sip.unregister() }
        }.value
    }

    /// Takes the phone off the server soon after a call, unless the driver may still call.
    private func releaseWhenIdle() {
        release?.cancel()
        release = Task { @MainActor in
            await wait(for: sip.call) { !$0.isActive }
            do { try await clock.sleep(Self.releaseAfterMs) } catch { return }
            await account.withLock {
                guard !Task.isCancelled, !isStanding, !sip.call.value.isActive, registeredWith != nil else { return }
                await dropSip()
            }
        }
    }

    // MARK: - The driver calls

    /// It rings only if the server says the call is for this phone, about the order that is going on, and still waiting.
    /// No answer from the server, asked a few times, turns it away too.
    private func checkOffered(_ callId: String) async {
        var isRinging = false
        while true {
            let reply = await readOffered(callId)
            guard let reply, let status = reply.call, status.mayRing(serverNowMs: reply.serverNowMs),
                  status.orderId == currentOrder(), let deadline = status.expiresAtMs else {
                callLog("incoming call not ringing (HTTP \(reply?.status ?? 0), \(reply?.call?.state.rawValue ?? "-"))")
                sip.turnAway(callId: callId)
                return
            }
            if !isRinging {
                isRinging = true
                sip.ring(callId: callId)
            }
            // The deadline may have moved by the time it is reached.
            let isSettled = await firstWithin(deadline - reply.serverNowMs, clock: clock) { () async -> Bool in
                await self.wait(for: self.sip.call) { $0 != .offered(callId: callId) && $0 != .incoming(callId: callId) }
                return true
            }
            if isSettled == true { return }
        }
    }

    /// Asked again when no answer comes: a connection left over from before is often dead.
    private func readOffered(_ callId: String) async -> CallReply? {
        for _ in 0..<Self.offeredRetries {
            if let reply = await readCall(callId) { return reply }
            try? await clock.sleep(Self.offeredRetryMs)
        }
        return await readCall(callId)
    }

    func isOver(_ callId: String) async -> Bool {
        for pause in Self.settleAfterMs {
            do { try await clock.sleep(pause) } catch { return false }
            let reply = await readCall(callId)
            // The id is what the backend needs to look into a call that does not end.
            callLog("last call on the server: \(reply?.call?.state.rawValue ?? "HTTP \(reply?.status ?? 0)") (callId \(callId))")
            if reply?.status == 404 || reply?.call?.state.isTerminal == true { return true }
        }
        return false
    }

    private struct CallReply {
        let status: Int
        let call: VoipCallStatus?
        let serverNowMs: Int64
    }

    /// Nil when no answer came, or there is no session to ask with.
    private func readCall(_ callId: String) async -> CallReply? {
        guard let url = api.endpoints.call(callId), let token = sessions.current?.accessToken,
              let reply = try? await api.get(url, bearer: token) else { return nil }
        let call = reply.isSuccess ? VoipContract.call(reply.body) : nil
        return CallReply(status: reply.status, call: call?.callId == callId ? call : nil,
                         serverNowMs: reply.serverNowMs ?? clock.wallMs())
    }

    /// Returns once `condition` holds, or when cancelled.
    private func wait<Value>(for subject: CurrentValueSubject<Value, Never>, _ condition: @escaping (Value) -> Bool) async {
        let met = OneShot<Void>()
        let watch = subject.sink { if condition($0) { met.finish(()) } }
        await met.wait(ifCancelled: ())
        watch.cancel()
    }

    // MARK: - Buttons

    func answer() { sip.answer() }
    func hangUp() { sip.hangUp() }
    func setMuted(_ muted: Bool) { sip.setMuted(muted) }
    func setSpeaker(_ on: Bool) { sip.setSpeaker(on) }

    /// Nothing of this passenger is left on the phone, even when the server cannot be reached.
    func logout() {
        let credential = sessions.take()
        let stale = registeredWith
        isTurnedAway = false
        sip.hangUp()
        Task { @MainActor in
            await account.withLock { if registeredWith === stale { await dropSip() } }
            if let credential { await sessions.close(credential) }
        }
    }
}
