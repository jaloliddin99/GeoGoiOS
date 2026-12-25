import Foundation

/// Time that only moves when a test says so.
@MainActor
private final class TestClock: SipClock {
    private(set) var now: TimeInterval = 0
    private var timers: [(due: TimeInterval, timer: SipTimer)] = []

    func after(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> SipTimer {
        let timer = SipTimer(action)
        timers.append((now + seconds, timer))
        return timer
    }

    func advance(_ seconds: TimeInterval) async {
        let end = now + seconds
        while let index = timers.indices.min(by: { timers[$0].due < timers[$1].due }), timers[index].due <= end {
            let next = timers.remove(at: index)
            now = next.due
            next.timer.fire()
            await settle()
        }
        now = end
        await settle()
    }
}

/// Lets every task on the main actor run until it has to wait for something.
@MainActor
private func settle() async {
    for _ in 0..<60 { await Task.yield() }
}

@MainActor
private final class FakeMedia: CallMedia {
    var accepted: [String] = []
    var isClosed = false
    var isRinging = false
    var isMicrophoneOff = false
    var isLoud = false
    var localDescription: String? { "local-sdp" }

    func offer() async throws -> String { "offer-sdp" }
    func accept(_ answer: String) async throws { accepted.append(answer) }
    func answer(_ offer: String) async throws -> String { "answer-to-\(offer)" }
    func setMuted(_ muted: Bool) { isMicrophoneOff = muted }
    func setSpeaker(_ on: Bool) { isLoud = on }
    func setRingback(_ on: Bool) { isRinging = on }
    func close() {
        isClosed = true
        isRinging = false
    }
}

/// The server's end of the wire, driven by each test.
@MainActor
private final class Rig: SipChannelFactory, CallMediaFactory {
    static let target = "sip:call_opaque@uz.example"
    static let challenge = "Digest realm=\"uz.example\", nonce=\"n1\", algorithm=MD5, qop=\"auth\""
    static let account = SipAccount(username: "d100", password: "s3cret", domain: "uz.example",
                                    registrar: URL(string: "wss://uz.example/ws")!, registrationExpiresSeconds: 120)

    private final class Wire: SipChannel {
        unowned let rig: Rig
        let onEvent: @MainActor (SipChannelEvent) -> Void

        init(rig: Rig, onEvent: @escaping @MainActor (SipChannelEvent) -> Void) {
            self.rig = rig
            self.onEvent = onEvent
        }

        func send(_ text: String) -> Bool {
            guard rig.wire === self else { return false }
            rig.sent.append(SipMessage.parse(text)!)
            return true
        }

        func close() {
            if rig.wire === self { rig.wire = nil }
            onEvent(.closed)
        }
    }

    let clock = TestClock()
    var sent: [SipMessage] = []
    var media: [FakeMedia] = []
    var log: [String] = []
    var connections = 0
    var isReachable = true
    /// Read once, when the agent is first used.
    var viaTransport = "WS"
    private var wire: Wire?
    private var onPath: (@MainActor (Bool) -> Void)?
    private(set) lazy var agent = SipUserAgent(channels: self, media: self, clock: clock, viaTransport: viaTransport,
                                               log: { [unowned self] in self.log.append($0) })

    func open(_ url: URL, onEvent: @escaping @MainActor (SipChannelEvent) -> Void) -> SipChannel? {
        connections += 1
        let next = Wire(rig: self, onEvent: onEvent)
        if isReachable { wire = next }
        onEvent(isReachable ? .opened : .closed)
        return next
    }

    func create(onPath: @escaping @MainActor (Bool) -> Void) throws -> CallMedia {
        self.onPath = onPath
        let sound = FakeMedia()
        media.append(sound)
        return sound
    }

    func last(_ method: String) -> SipMessage { sent.last { $0.method == method }! }
    func count(_ method: String) -> Int { sent.filter { $0.method == method }.count }

    func receive(_ message: SipMessage) async {
        wire!.onEvent(.message(message.encode()))
        await settle()
    }

    func reply(_ to: SipMessage, _ status: Int, _ body: String = "", _ extra: [SipHeader] = []) async {
        let target = to.header("To")!
        await receive(SipMessage.response(status, "x", [
            SipHeader("Via", to.header("Via")!),
            SipHeader("From", to.header("From")!),
            SipHeader("To", status > 100 && !target.contains("tag=") ? "\(target);tag=srv" : target),
            SipHeader("Call-ID", to.callId),
            SipHeader("CSeq", to.header("CSeq")!)
        ] + extra, body: body))
    }

    func fromServer(_ method: String, cseq: Int = 1, body: String = "") async {
        let invite = last("INVITE")
        await receive(SipMessage.request(method, "sip:me@x.invalid", [
            SipHeader("Via", "SIP/2.0/WSS server;branch=z9hG4bKsrv\(method)\(cseq)"),
            SipHeader("From", "<sip:peer@x>;tag=srv"),
            SipHeader("To", invite.header("From")!),
            SipHeader("Call-ID", invite.callId),
            SipHeader("CSeq", "\(cseq) \(method)"),
            SipHeader("Contact", "<sip:peer@10.0.0.1>")
        ], body: body))
    }

    static let incomingId = "f692757f-716b-49e1-b60c-170f64ff29af"

    /// An operator's call to this phone, or a later request of the same call.
    func called(_ method: String, body: String = "", callId: String = Rig.incomingId, dialog: String = "in-1") async {
        let answered = sent.last { !$0.isRequest && $0.callId == dialog && $0.status == 200 }
        await receive(SipMessage.request(method, "sip:me@x.invalid", [
            SipHeader("Via", "SIP/2.0/WSS s;branch=z9hG4bK\(dialog)"), SipHeader("From", "<sip:op@x>;tag=op"),
            SipHeader("To", answered?.header("To") ?? "<sip:d100@x>"), SipHeader("Call-ID", dialog),
            SipHeader("CSeq", "1 \(method)"), SipHeader("Contact", "<sip:op@10.0.0.1>"),
            SipHeader("X-GeoGo-Call-Id", callId)
        ], body: body))
    }

    func dropConnection() async {
        let old = wire!
        wire = nil
        old.onEvent(.closed)
        await settle()
    }

    func mediaPath(_ connected: Bool) async {
        onPath!(connected)
        await settle()
    }

    func registered() async {
        let result = Task { await agent.register(Rig.account) }
        await settle()
        await reply(last("REGISTER"), 401, "", [SipHeader("WWW-Authenticate", Rig.challenge)])
        await reply(last("REGISTER"), 200)
        let isRegistered = await result.value
        precondition(isRegistered)
    }

    func dialing() async {
        await registered()
        agent.invite(callId: "call-1", sipUri: Rig.target)
        await settle()
    }

    func answered() async {
        await reply(last("INVITE"), 200, "answer-sdp", [
            SipHeader("Contact", "<sip:peer@10.0.0.1:5066>"),
            SipHeader("Record-Route", "<sip:p1;lr>, <sip:p2;lr>")
        ])
    }

    func talking() async {
        await dialing()
        await answered()
        await mediaPath(true)
        precondition(isConnected)
    }

    var isConnected: Bool {
        if case .connected(callId: "call-1", connectedAt: _) = agent.call.value { return true }
        return false
    }

    func hasEnded(_ reason: SipEndReason, _ callId: String = "call-1") -> Bool {
        agent.call.value == .ended(callId: callId, reason: reason)
    }
}

@main
struct SipTests {
    @MainActor
    static func main() async {
        await checkRegistration()
        await checkInvite()
        await checkMuteAndSpeaker()
        await checkHangingUp()
        await checkEndings()
        await checkLostConnection()
        await checkServerRequests()
        await checkIncoming()
        await checkUnregister()
        checkMessages()
        checkDigest()
        print("PASS: SIP registration, one INVITE, CANCEL/BYE, reconnection, messages and digest")
    }

    @MainActor
    private static func checkRegistration() async {
        let rig = Rig()
        await rig.registered()
        let register = rig.last("REGISTER")
        precondition(register.requestUri == "sip:uz.example")
        // The server behind the TLS proxy never answers "SIP/2.0/WSS".
        precondition(rig.sent.allSatisfy { $0.header("Via")!.hasPrefix("SIP/2.0/WS ") })
        precondition(register.header("Authorization")!.contains("username=\"d100\""))
        precondition(rig.count("REGISTER") == 2)
        await rig.clock.advance(89)
        precondition(rig.count("REGISTER") == 2)
        await rig.clock.advance(2)
        precondition(rig.count("REGISTER") == 3)
        precondition(rig.last("REGISTER").callId == register.callId)
        precondition(rig.last("REGISTER").cseqNumber > register.cseqNumber)

        // The R6 test server answers only "SIP/2.0/WSS"; Contact stays transport=ws.
        let testServer = Rig()
        testServer.viaTransport = "WSS"
        await testServer.registered()
        precondition(testServer.sent.allSatisfy { $0.header("Via")!.hasPrefix("SIP/2.0/WSS ") })
        precondition(testServer.last("REGISTER").header("Contact")!.contains(";transport=ws>"))

        let refused = Rig()
        let result = Task { await refused.agent.register(Rig.account) }
        await settle()
        for _ in 0..<2 {
            await refused.reply(refused.last("REGISTER"), 401, "", [SipHeader("WWW-Authenticate", Rig.challenge)])
        }
        let isRegistered = await result.value
        precondition(!isRegistered && refused.agent.registration.value == .failed)
        await refused.clock.advance(300)
        precondition(refused.count("REGISTER") == 2, "A wrong password must not be tried forever")

        // Nobody answers: the caller gives up, and must not be left waiting.
        let silent = Rig()
        let waiting = Task { await silent.agent.register(Rig.account) }
        await settle()
        waiting.cancel()
        let wasCancelled = await waiting.value
        precondition(!wasCancelled)
        await silent.agent.unregister()
        precondition(silent.agent.registration.value == .idle)
    }

    @MainActor
    private static func checkInvite() async {
        let rig = Rig()
        await rig.registered()
        rig.agent.invite(callId: "call-1", sipUri: Rig.target)
        precondition(rig.agent.call.value == .dialing(callId: "call-1"))
        rig.agent.invite(callId: "call-2", sipUri: "sip:other@uz.example") // a second tap
        await settle()
        let invite = rig.last("INVITE")
        precondition(rig.count("INVITE") == 1 && invite.requestUri == Rig.target && invite.body == "offer-sdp")
        await rig.reply(invite, 180)
        precondition(rig.agent.call.value == .ringing(callId: "call-1") && rig.media[0].isRinging)
        await rig.answered()
        precondition(rig.agent.call.value == .ringing(callId: "call-1"), "No talking time before the sound")
        await rig.clock.advance(1)
        await rig.mediaPath(true)
        let connected = SipCall.connected(callId: "call-1", connectedAt: rig.clock.now)
        precondition(rig.agent.call.value == connected)
        await rig.clock.advance(10)
        await rig.mediaPath(true)
        precondition(rig.agent.call.value == connected, "Counted from the first sound")
        precondition(!rig.media[0].isRinging && rig.media[0].accepted == ["answer-sdp"])
        let ack = rig.last("ACK")
        precondition(ack.requestUri == "sip:peer@10.0.0.1:5066" && ack.cseqNumber == invite.cseqNumber)
        precondition(ack.headers("Route") == ["<sip:p2;lr>", "<sip:p1;lr>"])
        let log = rig.log.joined(separator: "\n")
        precondition(log.contains("SIP > SIP INVITE"))
        for secret in ["s3cret", "d100", "call_opaque", "Digest", "n1"] {
            precondition(!log.contains(secret), "Something secret was logged")
        }

        let challenged = Rig()
        await challenged.dialing()
        let first = challenged.last("INVITE")
        let challenge = [SipHeader("Proxy-Authenticate", Rig.challenge)]
        await challenged.reply(first, 407, "", challenge)
        let second = challenged.last("INVITE")
        precondition(challenged.last("ACK").branch == first.branch && second.callId == first.callId)
        precondition(second.cseqNumber == first.cseqNumber + 1 && second.header("Proxy-Authorization") != nil)
        precondition(challenged.agent.call.value == .dialing(callId: "call-1"))
        await challenged.reply(second, 407, "", challenge)
        precondition(challenged.count("INVITE") == 2 && challenged.hasEnded(.failed))

        let early = Rig()
        await early.dialing()
        await early.reply(early.last("INVITE"), 183, "answer-sdp")
        precondition(!early.media[0].isRinging, "The network's own sound replaces the local tone")
        await early.mediaPath(true)
        precondition(!early.isConnected, "Sound alone is no answer")
        await early.answered()
        precondition(early.media[0].accepted.count == 1 && early.isConnected)

        let unheard = Rig()
        await unheard.dialing()
        await unheard.answered()
        await unheard.clock.advance(7)
        precondition(unheard.isConnected, "Without news of the sound the time starts anyway")

        let unregistered = Rig()
        unregistered.agent.invite(callId: "call-1", sipUri: Rig.target)
        precondition(unregistered.hasEnded(.failed) && unregistered.sent.isEmpty)
    }

    @MainActor
    private static func checkMuteAndSpeaker() async {
        let rig = Rig()
        await rig.registered()
        rig.agent.setMuted(true)
        rig.agent.setSpeaker(true)
        rig.agent.invite(callId: "call-1", sipUri: Rig.target)
        await settle()
        precondition(rig.media[0].isMicrophoneOff && rig.media[0].isLoud, "Set before the call had sound")
        rig.agent.setMuted(false)
        precondition(!rig.media[0].isMicrophoneOff)
        rig.agent.setMuted(true)
        rig.agent.hangUp()
        rig.agent.invite(callId: "call-2", sipUri: Rig.target)
        await settle()
        precondition(!rig.media[1].isMicrophoneOff && !rig.media[1].isLoud, "A mute must not outlive its call")
    }

    @MainActor
    private static func checkHangingUp() async {
        let ringing = Rig()
        await ringing.dialing()
        let invite = ringing.last("INVITE")
        await ringing.reply(invite, 180)
        ringing.agent.hangUp()
        precondition(ringing.hasEnded(.localHangup))
        await settle()
        let cancel = ringing.last("CANCEL")
        precondition(cancel.branch == invite.branch && cancel.cseqNumber == invite.cseqNumber)
        precondition(ringing.media[0].isClosed)
        await ringing.reply(invite, 487)
        precondition(ringing.sent.last!.method == "ACK" && ringing.count("BYE") == 0)

        let early = Rig()
        await early.dialing()
        early.agent.hangUp()
        await settle()
        precondition(early.count("CANCEL") == 0, "CANCEL has to wait for a first response")
        await early.reply(early.last("INVITE"), 100)
        precondition(early.count("CANCEL") == 1)

        let crossed = Rig()
        await crossed.dialing()
        await crossed.reply(crossed.last("INVITE"), 180)
        crossed.agent.hangUp()
        await crossed.answered()
        precondition(crossed.sent.suffix(2).map { $0.method } == ["ACK", "BYE"] && crossed.hasEnded(.localHangup))

        let answered = Rig()
        await answered.talking()
        answered.agent.hangUp()
        await settle()
        let bye = answered.last("BYE")
        precondition(bye.toTag == "srv" && bye.cseqNumber > answered.last("INVITE").cseqNumber)
        precondition(answered.count("CANCEL") == 0)
        precondition(answered.media[0].isMicrophoneOff && !answered.media[0].isClosed,
                     "Silent at once, but the server reads a BYE only while sound arrives")
        await answered.reply(bye, 200)
        precondition(answered.media[0].isClosed)

        let unanswered = Rig()
        await unanswered.talking()
        unanswered.agent.hangUp()
        await unanswered.clock.advance(2)
        precondition(unanswered.media[0].isClosed, "The sound does not wait for ever")

        let next = Rig()
        await next.talking()
        next.agent.hangUp()
        next.agent.invite(callId: "call-2", sipUri: Rig.target)
        await settle()
        precondition(next.media[0].isClosed && !next.media[1].isClosed && !next.media[1].isMicrophoneOff)
    }

    @MainActor
    private static func checkEndings() async {
        let rig = Rig()
        await rig.registered()
        let endings: [(Int, SipEndReason)] = [
            (486, .busy), (603, .busy), (480, .noAnswer), (408, .noAnswer), (403, .failed), (503, .failed)
        ]
        for (status, reason) in endings {
            rig.agent.invite(callId: "call-\(status)", sipUri: Rig.target)
            await settle()
            await rig.reply(rig.last("INVITE"), status)
            precondition(rig.hasEnded(reason, "call-\(status)"))
        }
        precondition(rig.count("INVITE") == endings.count)

        let silent = Rig()
        await silent.dialing()
        await silent.clock.advance(33)
        precondition(silent.hasEnded(.failed) && silent.count("INVITE") == 1)

        let remote = Rig()
        await remote.talking()
        await remote.fromServer("BYE")
        precondition(remote.sent.last!.status == 200 && remote.hasEnded(.remoteHangup) && remote.media[0].isClosed)
    }

    @MainActor
    private static func checkLostConnection() async {
        let ringing = Rig()
        await ringing.dialing()
        await ringing.reply(ringing.last("INVITE"), 180)
        await ringing.dropConnection()
        precondition(ringing.hasEnded(.failed))
        await ringing.clock.advance(5)
        precondition(ringing.connections == 2 && ringing.count("INVITE") == 1, "Never redialled")

        let short = Rig()
        await short.talking()
        short.agent.networkChanged()
        await settle()
        await short.clock.advance(3)
        await short.reply(short.last("REGISTER"), 200)
        await short.clock.advance(60)
        precondition(short.isConnected)
        short.agent.hangUp()
        await settle()
        precondition(short.count("BYE") == 1)

        let long = Rig()
        await long.talking()
        long.isReachable = false
        await long.dropConnection()
        await long.clock.advance(20)
        precondition(long.isConnected)
        await long.clock.advance(6)
        precondition(long.hasEnded(.failed))
        await long.clock.advance(2)
        precondition(long.media[0].isClosed)

        let sound = Rig()
        await sound.talking()
        await sound.mediaPath(false)
        await sound.clock.advance(10)
        await sound.mediaPath(true)
        await sound.clock.advance(30)
        precondition(sound.isConnected)
        await sound.mediaPath(false)
        await sound.clock.advance(16)
        precondition(sound.hasEnded(.failed) && sound.count("BYE") == 1)
    }

    @MainActor
    private static func checkServerRequests() async {
        let rig = Rig()
        await rig.talking()
        await rig.fromServer("INVITE", cseq: 2, body: "new-offer")
        precondition(rig.sent.last!.status == 200 && rig.sent.last!.body == "answer-to-new-offer" && rig.isConnected)

    }

    @MainActor
    private static func checkIncoming() async {
        let id = Rig.incomingId
        func statuses(_ rig: Rig) -> [Int] { rig.sent.filter { !$0.isRequest }.map(\.status) }

        // Silent until the server has confirmed the call; then accepted, and hung up from here.
        let rig = Rig()
        await rig.registered()
        await rig.called("INVITE", body: "their-offer")
        precondition(rig.agent.call.value == .offered(callId: id) && statuses(rig) == [100])
        rig.agent.answer()
        await settle()
        precondition(rig.media.isEmpty, "nothing is accepted before it rings")
        rig.agent.ring(callId: id)
        precondition(rig.agent.call.value == .incoming(callId: id) && statuses(rig) == [100, 180])
        let tag = rig.sent.last!.toTag
        rig.agent.answer()
        await settle()
        precondition(statuses(rig) == [100, 180, 200] && rig.sent.last!.body == "answer-to-their-offer")
        precondition(tag != nil && rig.sent.last!.toTag == tag, "one dialog, one tag")
        precondition(rig.agent.call.value == .answering(callId: id))
        await rig.called("ACK")
        precondition(rig.agent.call.value == .answering(callId: id))
        await rig.mediaPath(true)
        precondition(rig.agent.call.value == .connected(callId: id, connectedAt: rig.clock.now))
        rig.agent.hangUp()
        let bye = rig.last("BYE")
        precondition(bye.callId == "in-1" && bye.fromTag == tag && bye.toTag == "op")
        precondition(rig.hasEnded(.localHangup, id) && rig.media[0].isMicrophoneOff)

        // Cancelled while the server was still being asked: the late answer must not ring.
        let cancelled = Rig()
        await cancelled.registered()
        await cancelled.called("INVITE", body: "their-offer")
        await cancelled.called("CANCEL")
        precondition(statuses(cancelled) == [100, 200, 487] && cancelled.hasEnded(.remoteHangup, id))
        cancelled.agent.ring(callId: id)
        precondition(statuses(cancelled).count == 3 && cancelled.hasEnded(.remoteHangup, id))

        // The driver's "no" and the server's "not yours" are different answers.
        for (isDriver, status) in [(true, 603), (false, 480)] {
            let refused = Rig()
            await refused.registered()
            await refused.called("INVITE", body: "their-offer")
            if isDriver {
                refused.agent.ring(callId: id)
                refused.agent.hangUp()
            } else {
                refused.agent.turnAway(callId: id)
            }
            precondition(refused.sent.last!.status == status && !refused.agent.call.value.isActive)
            precondition(refused.media.isEmpty, "the microphone was never opened")
        }

        // No id to check means no ringing, a second call is busy, an unchecked one does not wait for ever.
        let odd = Rig()
        await odd.registered()
        await odd.called("INVITE", body: "their-offer", callId: "not-an-id")
        precondition(odd.sent.last!.status == 480 && odd.agent.call.value == .idle)
        await odd.called("INVITE", body: "their-offer", dialog: "in-2")
        await odd.called("INVITE", body: "their-offer", dialog: "in-3")
        precondition(odd.sent.last!.status == 486 && odd.agent.call.value == .offered(callId: id))
        await odd.clock.advance(21)
        precondition(odd.sent.last { !$0.isRequest }!.status == 480 && odd.hasEnded(.failed, id))
    }

    @MainActor
    private static func checkUnregister() async {
        let rig = Rig()
        await rig.registered()
        let done = Task { await rig.agent.unregister() }
        await settle()
        precondition(rig.last("REGISTER").header("Expires") == "0")
        await rig.reply(rig.last("REGISTER"), 200)
        await done.value
        precondition(rig.agent.registration.value == .idle)
        await rig.clock.advance(300)
        precondition(rig.connections == 1)
    }

    private static func checkMessages() {
        let message = SipMessage.parse(
            "SIP/2.0 200 OK\r\nv: SIP/2.0/WSS a;branch=z9hG4bK1\r\nf: \"A, B\" <sip:a@x;p=1>;tag=ft\r\n"
                + "t: <sip:b@x>;tag=tt\r\ni: id\r\nCSeq: 7 INVITE\r\nRecord-Route: <sip:p1;lr>,\r\n <sip:p2;lr>\r\n"
                + "l: 3\r\n\r\nabc"
        )!
        precondition(message.fromTag == "ft" && message.toTag == "tt" && message.branch == "z9hG4bK1")
        precondition(message.callId == "id" && message.cseqNumber == 7 && message.cseqMethod == "INVITE")
        precondition(message.headers("Record-Route") == ["<sip:p1;lr>", "<sip:p2;lr>"] && message.body == "abc")
        precondition(SipMessage.uriOf(message.header("From")!) == "sip:a@x;p=1")
        precondition(SipMessage.parse("\r\n\r\n") == nil && SipMessage.parse("hello") == nil)

        // Content-Length counts bytes, and an SDP body keeps its own line ends.
        let sdp = "v=0\r\ns=қўнғироқ\r\n"
        let encoded = SipMessage.response(200, "OK", [SipHeader("Call-ID", "1")], body: sdp).encode()
        precondition(encoded.contains("Content-Length: \(Array(sdp.utf8).count)\r\n"))
        precondition(SipMessage.parse(encoded)!.body == sdp && SipMessage.parse(encoded)!.callId == "1")
    }

    private static func checkDigest() {
        // RFC 7616 §3.9.1, both answers.
        func answer(_ algorithm: String) -> String {
            let response = SipMessage.parse(
                "SIP/2.0 401 x\r\nWWW-Authenticate: Digest realm=\"http-auth@example.org\", qop=\"auth, auth-int\", "
                    + "algorithm=\(algorithm), nonce=\"7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v\", "
                    + "opaque=\"FQhe\"\r\n\r\n"
            )!
            let header = SipChallenge.from(response)!.answer(
                username: "Mufasa", password: "Circle of Life", method: "GET", uri: "/dir/index.html",
                cnonce: "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ"
            )
            precondition(header.name == "Authorization")
            return header.value
        }
        let md5 = answer("MD5")
        precondition(md5.contains("response=\"8ca523f5e9506fed4657c9700eebdbec\""))
        precondition(md5.contains("nc=00000001") && md5.contains("opaque=\"FQhe\""))
        precondition(answer("SHA-256").contains(
            "response=\"753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1\""))
    }
}
