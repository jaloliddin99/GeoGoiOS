import Foundation

/// The passenger's session with the call server: bootstrap, one-time grant, session. It lasts 15 minutes; `extend` moves
/// that on, during a call too. One that has run out is replaced by `VoipCalls`.
///
/// Kept in memory only. One owner at a time: `take` at logout ends it here at once.
@MainActor
final class VoipSession {
    @MainActor
    final class Credential {
        /// A call begun with less than this left could outlive its session while being set up.
        private static let setUpMs: Int64 = 30_000

        let accessToken: String
        let sip: SipAccount
        /// May call the driver. This and `incoming` are the server's word and are never assumed.
        let appToApp: Bool
        let incoming: Bool
        /// For the next call's sound; extending the session replaces them.
        fileprivate(set) var iceServers: [IceServer]
        /// Set when the server no longer accepts it.
        var isSpent = false
        fileprivate var endsAtMs: Int64
        private let clock: VoipClock

        fileprivate init(_ grant: VoipSessionGrant, endsAtMs: Int64, clock: VoipClock) {
            accessToken = grant.accessToken
            sip = grant.sip
            appToApp = grant.appToApp
            incoming = grant.incoming
            iceServers = grant.iceServers
            self.endsAtMs = endsAtMs
            self.clock = clock
        }

        var leftMs: Int64 { isSpent ? 0 : max(endsAtMs - clock.elapsedMs(), 0) }
        /// How long it can still start a call; 0 means a new one is due.
        var usableMs: Int64 { max(leftMs - Self.setUpMs, 0) }
    }

    /// `status` is nil when no answer came. `code` is safe to log.
    struct Unavailable: Error {
        var status: Int?
        var code: String?
    }

    private static let attempts = 3
    private static let retryMs: Int64 = 500

    private(set) var current: Credential?
    private let api: VoipApi
    private let clock: VoipClock
    private let deviceId: String
    private var owner = 0
    /// The pass from the test login, good for one session. How the app's ordinary login will take its place is open.
    private var pass: String?

    init(api: VoipApi, clock: VoipClock, deviceId: String) {
        self.api = api
        self.clock = clock
        self.deviceId = deviceId
    }

    /// Whether there is a session to call with, or the means to open one.
    var canSignIn: Bool { pass != nil || (current?.usableMs ?? 0) > 0 }

    /// The next session is opened with `newPass`, in place of the one in use.
    func use(pass newPass: String) {
        pass = newPass
        current?.isSpent = true
    }

    /// Opens a new session; the caller has ended any earlier one. Throws `Unavailable`.
    func open() async throws -> Credential {
        let openedFor = owner
        guard let pass else { throw Unavailable(code: "not logged in") }
        self.pass = nil
        // In a task of its own, seen through even if nobody waits any more: a session opened on the server and not known
        // here could block the next one.
        let credential = try await Task { @MainActor in try await self.exchange(try await self.requestGrant(pass)) }.value
        guard owner == openedFor else {
            await close(credential)
            throw Unavailable(code: "signed out")
        }
        current = credential
        return credential
    }

    /// Moves the end of `credential` with the pass of a new test login. Throws `Unavailable`.
    func extend(_ credential: Credential, pass: String) async throws {
        let grant = try await requestGrant(pass)
        let reply = try await answer { try await self.api.post(self.api.endpoints.refresh, ["grant": grant], bearer: credential.accessToken) }
        guard let refresh = VoipContract.refresh(reply.body) else { throw Unavailable(status: reply.status, code: "unexpected answer") }
        credential.endsAtMs = endsAt(refresh.expiresAtMs, reply)
        credential.iceServers = refresh.iceServers
        // The token and the SIP account stay, unless the server says otherwise.
        if refresh.sipCredentialsChanged { credential.isSpent = true }
    }

    /// Ends `credential` on the server as well. Best effort: it runs out by itself.
    func close(_ credential: Credential) async {
        if current === credential { current = nil }
        let api = api
        _ = await Task { @MainActor in try? await api.delete(api.endpoints.session, bearer: credential.accessToken) }.value
    }

    /// For logout: nothing of this passenger is left here. The caller still ends the returned one.
    func take() -> Credential? {
        owner += 1
        pass = nil
        defer { current = nil }
        return current
    }

    /// The grant works once and for 30 seconds, so it is never kept.
    private func requestGrant(_ pass: String) async throws -> String {
        let fields = ["deviceId": deviceId]
        let reply = try await answer { try await self.api.post(self.api.endpoints.bootstrap, fields, bearer: pass) }
        guard let grant = VoipContract.grant(reply.body) else { throw Unavailable(status: reply.status, code: "unexpected answer") }
        return grant
    }

    private func exchange(_ grant: String) async throws -> Credential {
        let reply = try await answer { try await self.api.post(self.api.endpoints.sessions, ["grant": grant]) }
        guard let session = VoipContract.session(reply.body) else { throw Unavailable(status: reply.status, code: "unexpected answer") }
        return Credential(session, endsAtMs: endsAt(session.expiresAtMs, reply), clock: clock)
    }

    /// On this phone's clock. "Now" is the server's own, so that a phone with a wrong clock does not take every session
    /// for over, or for good for hours.
    private func endsAt(_ expiresAtMs: Int64, _ reply: VoipReply) -> Int64 {
        clock.elapsedMs() + expiresAtMs - (reply.serverNowMs ?? clock.wallMs())
    }

    /// A successful answer. Sent again when the connection breaks: the pass it carries works once, so a request that
    /// never arrived would cost a new login. If it did arrive, the server just refuses the second one.
    private func answer(_ send: @MainActor () async throws -> VoipReply) async throws -> VoipReply {
        for attempt in 0..<Self.attempts {
            if attempt > 0 { try? await clock.sleep(Self.retryMs) }
            guard let reply = try? await send() else {
                callLog("sign-in: no answer")
                continue
            }
            guard reply.isSuccess else { throw Unavailable(status: reply.status, code: VoipContract.errorCode(reply.body)) }
            return reply
        }
        throw Unavailable(code: "no answer")
    }
}
