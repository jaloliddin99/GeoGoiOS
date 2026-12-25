import Combine
import Foundation

private func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
    precondition(condition, "FlowTests line \(line): \(message)")
}

private func json(_ text: String) -> Data { Data(text.utf8) }

private let callId = "f692757f-716b-49e1-b60c-170f64ff29af"
private let serverNow = VoipContract.instantMs("2026-12-18T11:00:00Z")

private func sessionBody(
    transport: String = "wss", registrar: String = "wss://calls.test/sip",
    capabilities: String = #"{"appToApp":true,"incoming":true}"#, ice: String = "[]"
) -> String {
    #"{"accessToken":"tok","expiresAt":"2026-12-18T11:15:00.000Z","sip":{"username":"u","password":"p","domain":"calls.test","#
        + #""registrar":"\#(registrar)","transport":"\#(transport)","registrationExpires":120},"capabilities":\#(capabilities),"iceServers":\#(ice)}"#
}

private func refusal(_ status: Int, _ code: String) -> VoipReply {
    VoipReply(status: status, body: json(#"{"error":{"code":"\#(code)"}}"#), serverNowMs: serverNow)
}

private func status(_ state: String, direction: String = "incoming", order: Int = 700) -> VoipReply {
    let body = #"{"callId":"\#(callId)","state":"\#(state)","direction":"\#(direction)","orderId":"\#(order)","expiresAt":"2026-12-18T11:00:45Z"}"#
    return VoipReply(status: 200, body: json(body), serverNowMs: serverNow)
}

/// Lets everything already runnable on the main actor run until it waits for something.
@MainActor
private func settle() async {
    for _ in 0..<200 { await Task.yield() }
}

/// Time that moves only when a test says so.
@MainActor
private final class ManualClock {
    private struct Sleeper {
        let id: UUID
        let due: Int64
        let continuation: CheckedContinuation<Void, Error>
    }

    private(set) var now: Int64 = 1_000_000
    private var sleepers: [Sleeper] = []

    var clock: VoipClock {
        VoipClock(elapsedMs: { self.now }, wallMs: { serverNow! }, sleep: { try await self.sleep($0) })
    }

    /// In steps, so that whatever wakes up can go to sleep again on the way.
    func advance(_ milliseconds: Int64) async {
        let end = now + milliseconds
        await settle()
        while now < end {
            now = min(end, sleepers.map(\.due).filter { $0 > now }.min() ?? end)
            let due = sleepers.filter { $0.due <= now }
            sleepers.removeAll { $0.due <= now }
            due.forEach { $0.continuation.resume() }
            await settle()
        }
    }

    private func sleep(_ milliseconds: Int64) async throws {
        try Task.checkCancellation()
        let id = UUID()
        let due = now + max(milliseconds, 1)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.sleepers.append(Sleeper(id: id, due: due, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}

/// Without an entry in `script` a request succeeds as the guide says.
@MainActor
private final class FakeServer: VoipHttp {
    /// By "METHOD last-path-part", used up in order; nil means that no answer came.
    var script: [String: [VoipReply?]] = [:]
    var capabilities = #"{"appToApp":true,"incoming":true}"#
    private(set) var requests: [URLRequest] = []

    var log: [String] { requests.map(Self.name) }
    func count(_ name: String) -> Int { log.filter { $0 == name }.count }
    func clear() { requests = [] }

    private static func name(_ request: URLRequest) -> String {
        "\(request.httpMethod ?? "") \(request.url?.lastPathComponent ?? "")"
    }

    func send(_ request: URLRequest) async throws -> VoipReply {
        requests.append(request)
        let name = Self.name(request)
        if var queue = script[name], !queue.isEmpty {
            let next = queue.removeFirst()
            script[name] = queue
            guard let next else { throw URLError(.timedOut) }
            return next
        }
        switch name {
        case "POST bootstrap": return good(200, #"{"appId":"geogo-client","grant":"grant","expiresIn":30}"#)
        case "POST sessions": return good(201, sessionBody(capabilities: capabilities))
        case "POST refresh": return good(200, #"{"expiresAt":"2026-12-18T11:15:00Z","sipCredentialsChanged":false,"iceServers":[{"urls":["stun:new"]}]}"#)
        case "POST call-intents": return good(201, #"{"callId":"\#(callId)","sipUri":"sip:once@calls.test","expiresAt":"2026-12-18T11:00:30Z"}"#)
        default: return good(200, "{}")
        }
    }

    private func good(_ status: Int, _ body: String) -> VoipReply {
        VoipReply(status: status, body: json(body), serverNowMs: serverNow)
    }
}

@MainActor
private final class FakeSip: SipClient {
    let registration = CurrentValueSubject<SipRegistration, Never>(.idle)
    let call = CurrentValueSubject<SipCall, Never>(.idle)
    private(set) var events: [String] = []

    func register(_ account: SipAccount) async -> Bool {
        events.append("register")
        registration.send(.registered)
        return true
    }

    func unregister() async {
        events.append("unregister")
        registration.send(.idle)
    }

    func invite(callId: String, sipUri: String) {
        guard !call.value.isActive else { return }
        events.append("invite")
        call.send(.dialing(callId: callId))
    }

    func hangUp() {
        guard let id = call.value.activeCallId else { return }
        events.append("hangUp")
        call.send(.ended(callId: id, reason: .localHangup))
    }

    func ring(callId: String) {
        events.append("ring")
        call.send(.incoming(callId: callId))
    }

    func turnAway(callId: String) {
        events.append("turnAway")
        call.send(.ended(callId: callId, reason: .failed))
    }

    func answer() {}
    func setMuted(_ muted: Bool) {}
    func setSpeaker(_ on: Bool) {}
}

@MainActor
private final class World {
    let time = ManualClock()
    let server = FakeServer()
    let sip = FakeSip()
    var isMicrophoneAllowed = true
    let hasDriver = CurrentValueSubject<Bool, Never>(true)
    lazy var api = VoipApi(endpoints: VoipEndpoints("https://calls.test/")!, http: server)
    lazy var sessions = VoipSession(api: api, clock: time.clock, deviceId: "device-0123456789abcdef")
    lazy var calls = VoipCalls(sip: sip, api: api, sessions: sessions, clock: time.clock,
                               isMicrophoneAllowed: { self.isMicrophoneAllowed }, currentOrder: { 700 })

    /// Runs `work` to its end while time passes.
    func finish<Value>(_ work: @escaping @MainActor () async -> Value) async -> Value {
        var result: Value?
        let task = Task { @MainActor in result = await work() }
        for _ in 0..<400 where result == nil { await time.advance(500) }
        precondition(result != nil, "never finished")
        await task.value
        return result!
    }

    func signedIn() async -> World {
        let isReady = await calls.signIn(pass: "pass")
        precondition(isReady)
        return self
    }

    func call() async -> CallStart { await finish { await self.calls.callDriver(orderId: 700) } }
}

@main @MainActor
private enum FlowTests {
    static func main() async {
        contract()
        await signingIn()
        await oneTapOneCall()
        await refusals()
        await waitingForTheDriversApp()
        await sessionsRunOutAndAreExtended()
        await incomingCalls()
        await standingBy()
        await hangingUpAndLoggingOut()
        print("Calls, session and flow: passed")
    }

    static func contract() {
        expect(VoipEndpoints("https://calls.test/")?.refresh.absoluteString == "https://calls.test/v1/voip/app/sessions/refresh")
        for bad in ["", "http://calls.test", "https://", "https://u:p@calls.test", "https://calls.test?x=1", "https://ca lls.test"] {
            expect(VoipEndpoints(bad) == nil, bad)
        }
        let endpoints = VoipEndpoints("https://calls.test")!
        expect(endpoints.call(callId)?.absoluteString == "https://calls.test/v1/voip/app/calls/\(callId)")
        expect(endpoints.call("../session") == nil && endpoints.call(callId.uppercased()) == nil)

        expect(VoipContract.grant(json(#"{"appId":"geogo-client","grant":"g"}"#)) == "g")
        expect(VoipContract.grant(json(#"{"appId":"uzdriver","grant":"g"}"#)) == nil, "a grant for another app")

        let ice = #"[{"urls":["stun:a","http:b"]},{"urls":["turn:c"]},{"urls":["turns:d"],"username":"u","credential":"c"}]"#
        let session = VoipContract.session(json(sessionBody(ice: ice)))
        expect(session?.iceServers.map(\.urls) == [["stun:a"], ["turns:d"]], "TURN needs both of its credentials")
        expect(session?.appToApp == true && session?.incoming == true)
        expect(VoipContract.session(json(sessionBody(capabilities: "{}")))?.appToApp == false, "never assumed")
        expect(VoipContract.session(json(sessionBody(transport: "ws"))) == nil)
        expect(VoipContract.session(json(sessionBody(registrar: "ws://calls.test"))) == nil, "only over TLS")

        expect(VoipContract.intent(json(#"{"callId":"1","sipUri":"sip:a@b"}"#)) != nil)
        expect(VoipContract.intent(json(#"{"callId":"1","sipUri":"sip:a@b","automaticPstn":true}"#)) == nil, "no paid phone call")
        expect(VoipContract.intent(json(#"{"callId":"1","sipUri":"tel:1"}"#)) == nil)

        let now = serverNow!
        expect(VoipContract.call(status("ringing").body)?.mayRing(serverNowMs: now) == true)
        expect(VoipContract.call(status("ringing").body)?.mayRing(serverNowMs: now + 45_000) == false, "too late")
        expect(VoipContract.call(status("connected").body)?.mayRing(serverNowMs: now) == false)
        expect(VoipContract.call(status("ringing", direction: "outgoing").body)?.mayRing(serverNowMs: now) == false)
        expect(VoipContract.call(status("something new").body)?.state == .unknown)
        expect(VoipContract.errorCode(json(#"{"code":"WINDOW_CLOSED"}"#)) == "WINDOW_CLOSED")
        expect(VoipContract.errorCode(json(#"{"error":{"code":"a secret, by mistake"}}"#)) == nil, "only a code is ever logged")
        expect(VoipContract.httpDateMs("Fri, 18 Dec 2026 11:00:00 GMT") == now)
    }

    static func signingIn() async {
        let world = World()
        expect(world.calls.sessionLeftMs == 0)
        let isReady = await world.calls.signIn(pass: "pass")
        expect(isReady && world.sip.events == ["register"] && world.calls.sessionLeftMs == 900_000)
        expect(world.server.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer pass", nil])

        // The pass works once: a lost request is sent again, a refused one is not.
        let shaky = World()
        shaky.server.script["POST bootstrap"] = [nil, nil]
        let shakyIsReady = await shaky.finish { await shaky.calls.signIn(pass: "pass") }
        expect(shakyIsReady && shaky.server.count("POST bootstrap") == 3)
        let refused = World()
        refused.server.script["POST bootstrap"] = [refusal(401, "LOGIN_REQUIRED")]
        let refusedIsReady = await refused.calls.signIn(pass: "pass")
        expect(!refusedIsReady && refused.server.log == ["POST bootstrap"] && refused.sip.events.isEmpty)
    }

    static func oneTapOneCall() async {
        let world = await World().signedIn()
        let nobody = await world.finish { await world.calls.callDriver(orderId: 0) }
        expect(nobody == .refused(.failed))

        // No answer, then a busy server: the same key and body each time, and one INVITE.
        world.server.script["POST call-intents"] = [nil, refusal(503, "SERVICE_UNAVAILABLE")]
        let result = await world.call()
        expect(result == .ready(callId: callId))
        let sent = world.server.requests.filter { $0.url?.lastPathComponent == "call-intents" }
        expect(sent.count == 3 && Set(sent.map { $0.value(forHTTPHeaderField: "Idempotency-Key") }).count == 1)
        expect(Set(sent.map(\.httpBody)) == [json(#"{"orderId":"700","target":"driver"}"#)])
        expect(world.sip.events.filter { $0 == "invite" }.count == 1)
        let second = await world.call()
        expect(second == .refused(.callInProgress))

        let muted = await World().signedIn()
        muted.isMicrophoneAllowed = false
        let withoutMicrophone = await muted.call()
        expect(withoutMicrophone == .refused(.microphoneDenied) && muted.server.count("POST call-intents") == 0)
    }

    static func refusals() async {
        let expected: [(VoipReply?, CallRefusal, Int)] = [
            (refusal(403, "CALL_NOT_ALLOWED"), .notAllowed, 1), (refusal(409, "CALL_IN_PROGRESS"), .callInProgress, 1),
            (refusal(503, "cleanup_pending"), .callInProgress, 1), (refusal(503, "WINDOW_CLOSED"), .tryLater, 1),
            (refusal(429, "RATE_LIMITED"), .tryLater, 4), (nil, .network, 4), (refusal(400, "BAD"), .failed, 1)
        ]
        for (reply, reason, requests) in expected {
            let world = await World().signedIn()
            world.server.script["POST call-intents"] = Array(repeating: reply, count: 20)
            let result = await world.call()
            expect(result == .refused(reason), "\(reason)")
            expect(world.server.count("POST call-intents") == requests && !world.sip.events.contains("invite"), "\(reason)")
        }

        let notForThem = World()
        notForThem.server.capabilities = #"{"appToApp":false,"incoming":true}"#
        _ = await notForThem.calls.signIn(pass: "pass")
        let result = await notForThem.call()
        expect(result == .refused(.unavailable) && notForThem.server.count("POST call-intents") == 0)

        let signedOut = World()
        var asked = 0
        signedOut.calls.signInForCall = { asked += 1 }
        let withoutSession = await signedOut.call()
        expect(withoutSession == .refused(.unavailable) && asked == 1)
        signedOut.calls.signInForCall = { _ = await signedOut.calls.signIn(pass: "pass") }
        let afterSigningIn = await signedOut.call()
        expect(afterSigningIn == .ready(callId: callId))
    }

    static func waitingForTheDriversApp() async {
        let world = await World().signedIn()
        world.server.script["POST call-intents"] = Array(repeating: refusal(409, "PEER_UNAVAILABLE"), count: 5)
        let result = await world.call()
        expect(result == .ready(callId: callId) && world.server.count("POST call-intents") == 6)
        let alone = await World().signedIn()
        alone.server.script["POST call-intents"] = Array(repeating: refusal(409, "PEER_UNAVAILABLE"), count: 50)
        let never = await alone.call()
        expect(never == .refused(.peerUnavailable) && alone.server.count("POST call-intents") == 13)
    }

    static func sessionsRunOutAndAreExtended() async {
        let world = await World().signedIn()
        await world.time.advance(600_000)
        expect(world.calls.sessionLeftMs == 300_000)
        let isExtended = await world.calls.extend(pass: "second")
        expect(isExtended && world.calls.sessionLeftMs == 900_000)
        expect(world.sessions.current?.iceServers.map(\.urls) == [["stun:new"]])
        world.server.script["POST refresh"] = [refusal(401, "LOGIN_REQUIRED")]
        let isRefused = await world.calls.extend(pass: "third")
        expect(!isRefused && world.calls.sessionLeftMs == 900_000, "the session goes on as it was")

        // A new pass opens a new session, and the old one is ended on the server first.
        world.server.clear()
        let isReady = await world.finish { await world.calls.signIn(pass: "fourth") }
        expect(isReady && world.server.log == ["DELETE session", "POST bootstrap", "POST sessions"])

        // Under a call nothing is replaced.
        _ = await world.call()
        let duringCall = await world.calls.signIn(pass: "fifth")
        expect(!duringCall && world.calls.isInCall)
    }

    static func incomingCalls() async {
        let good = await World().signedIn()
        good.server.script["GET \(callId)"] = [nil, status("reserving"), status("connected")]
        good.sip.call.send(.offered(callId: callId))
        await good.time.advance(600)
        expect(good.sip.events.last == "ring")
        // Past the deadline the server is asked again, and says that it no longer rings.
        await good.time.advance(46_000)
        expect(good.sip.events.last == "turnAway")

        for reply in [status("ringing", order: 701), status("ended"), status("ringing", direction: "outgoing"), refusal(404, "NOT_FOUND")] {
            let world = await World().signedIn()
            world.server.script["GET \(callId)"] = [reply]
            world.sip.call.send(.offered(callId: callId))
            await settle()
            expect(world.sip.events.last == "turnAway" && !world.sip.events.contains("ring"))
        }
        let silent = await World().signedIn()
        silent.server.script["GET \(callId)"] = [nil, nil, nil, nil]
        silent.sip.call.send(.offered(callId: callId))
        await silent.time.advance(5_000)
        expect(silent.sip.events.last == "turnAway" && silent.server.count("GET \(callId)") == 4)
    }

    static func standingBy() async {
        let world = World()
        world.calls.standBy(world.hasDriver.eraseToAnyPublisher())
        await settle()
        expect(world.server.requests.isEmpty, "nothing without a pass")
        _ = await world.calls.signIn(pass: "pass")
        await world.time.advance(60_000)
        expect(world.sip.registration.value == .registered, "the driver can call at any time")

        // The order is over: the phone is taken off the server.
        world.hasDriver.send(false)
        await world.time.advance(11_000)
        expect(world.sip.registration.value == .idle && world.sip.events == ["register", "unregister"])

        // Without a driver to wait for, a call registers the phone, and it is released afterwards.
        let brief = World()
        brief.hasDriver.send(false)
        brief.calls.standBy(brief.hasDriver.eraseToAnyPublisher())
        _ = await brief.calls.signIn(pass: "pass")
        _ = await brief.call()
        await brief.time.advance(60_000)
        expect(brief.sip.registration.value == .registered, "never under a call")
        brief.sip.hangUp()
        await brief.time.advance(11_000)
        expect(brief.sip.registration.value == .idle)

        // The SIP server refuses the account: the session is spent, and without a new pass nothing is opened.
        let refused = await World().signedIn()
        refused.calls.standBy(refused.hasDriver.eraseToAnyPublisher())
        await refused.time.advance(1_000)
        refused.sip.registration.send(.failed)
        await refused.time.advance(100_000)
        expect(refused.calls.sessionLeftMs == 0 && refused.server.count("POST sessions") == 1)
    }

    static func hangingUpAndLoggingOut() async {
        // Given up while the server is still being asked: nobody is called.
        let world = await World().signedIn()
        world.server.script["POST call-intents"] = Array(repeating: refusal(409, "PEER_UNAVAILABLE"), count: 3)
        let attempt = Task { @MainActor in await world.calls.callDriver(orderId: 700) }
        await world.time.advance(3_000)
        attempt.cancel()
        await world.time.advance(20_000)
        _ = await attempt.value
        expect(!world.sip.events.contains("invite"))

        let leaving = await World().signedIn()
        _ = await leaving.call()
        leaving.calls.logout()
        expect(leaving.calls.sessionLeftMs == 0 && !leaving.calls.isInCall, "at once")
        await leaving.time.advance(5_000)
        expect(leaving.sip.registration.value == .idle && leaving.server.log.last == "DELETE session")
        let after = await leaving.call()
        expect(after == .refused(.unavailable))
        leaving.server.script["GET \(callId)"] = [nil, status("cleanup_pending"), status("ended")]
        let withoutSession = await leaving.finish { await leaving.calls.isOver(callId) }
        expect(!withoutSession, "nobody to ask with")

        let talked = await World().signedIn()
        talked.server.script["GET \(callId)"] = [nil, status("cleanup_pending"), status("ended")]
        let isOver = await talked.finish { await talked.calls.isOver(callId) }
        expect(isOver && talked.server.count("GET \(callId)") == 3)
    }
}
