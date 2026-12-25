import Combine
import Foundation

/// The SIP half of a phone, over one WebSocket (RFC 3261 + RFC 7118): one account, one call at a
/// time, sound left to `CallMedia`. An incoming call is answered with 100 only, until `ring` says the
/// server has confirmed it (guide, section 8).
///
/// Everything here runs on the main actor, so a state can only change across an `await`; each step
/// checks what it needs again afterwards.
///
/// It never dials by itself. One `invite` is one SIP call; the only thing ever sent twice is the same
/// INVITE with the credentials the server asked for.
///
/// `log` receives method names and status codes only, never a message: those carry credentials.
@MainActor
final class SipUserAgent: SipClient {
    let registration = CurrentValueSubject<SipRegistration, Never>(.idle)
    let call = CurrentValueSubject<SipCall, Never>(.idle)

    private final class Link {
        let channel: SipChannel
        let opened: SipSignal<Bool>
        let closed: SipSignal<Void>

        init(channel: SipChannel, opened: SipSignal<Bool>, closed: SipSignal<Void>) {
            self.channel = channel
            self.opened = opened
            self.closed = closed
        }
    }

    private final class Dialog {
        let callId: String
        let localUri: String
        let remoteUri: String
        let sipCallId: String
        let isIncoming: Bool
        let localTag = SipUserAgent.token(10)
        var remoteTag: String?
        var remoteTarget: String
        var routes: [String] = []
        var cseq = 0

        var media: CallMedia?
        /// Ours, or the caller's for an incoming call.
        var invite: SipMessage?
        var bye: SipMessage?
        var authenticated = false
        var provisional = false
        var cancelRequested = false
        /// Applying the other side's SDP; true once it worked.
        var answer: Task<Bool, Never>?

        /// One side has answered the other: from here on the call ends with BYE, not CANCEL.
        var confirmed = false
        /// Both sides know of the answer, and the sound can flow. Together they are the conversation.
        var established = false
        var hasSound = false
        var over = false

        /// Whichever deadline applies now: an answer to INVITE, ringing, CANCEL or BYE.
        var timer: SipTimer?

        /// Counts down after the connection or the sound is lost, unless it comes back.
        var lost: SipTimer?

        /// Notes in the log how the sound is doing; see `watchSound`.
        var isWatched = false

        init(callId: String, localUri: String, remoteUri: String, incomingSipCallId: String? = nil) {
            self.callId = callId
            self.sipCallId = incomingSipCallId ?? SipUserAgent.token(20)
            self.isIncoming = incomingSipCallId != nil
            self.localUri = localUri
            self.remoteUri = remoteUri
            self.remoteTarget = remoteUri
        }
    }

    private let channels: SipChannelFactory
    private let media: CallMediaFactory
    private let clock: SipClock
    /// "WS" or "WSS", whichever the server answers; see `via()`.
    private let viaTransport: String
    private let log: (String) -> Void

    private var account: SipAccount?
    private var contactUser = ""
    private var contactHost = ""
    private var registerCallId = ""
    private var registerCseq = 0
    private var loop: Task<Void, Never>?
    private var link: Link?
    private var retryNow = SipSignal<Void>()
    private var registrationWaiters: [SipSignal<Void>] = []
    private var transactions: [String: SipSignal<SipMessage>] = [:]

    /// The call in progress, plus any that is still being wound down with the server.
    private var dialogs: [String: Dialog] = [:]
    private var current: Dialog?

    /// Kept apart from the media: both buttons work before the call has any sound to apply them to.
    /// They last for one call, so that a mute never silently carries over into the next one.
    private var isMuted = false
    private var isSpeakerOn = false

    /// Whatever tells this agent about network changes lives as long as it does.
    var networkMonitor: AnyObject?

    init(channels: SipChannelFactory, media: CallMediaFactory, clock: SipClock, viaTransport: String = "WS",
         log: @escaping (String) -> Void) {
        self.channels = channels
        self.media = media
        self.clock = clock
        self.viaTransport = viaTransport
        self.log = log
    }

    // MARK: - SipClient

    func register(_ account: SipAccount) async -> Bool {
        guard !Task.isCancelled else { return false }
        if loop == nil || !isCurrent(account) {
            stopRegistering()
            self.account = account
            contactUser = SipUserAgent.token(8)
            contactHost = "\(SipUserAgent.token(12)).invalid"
            registerCallId = SipUserAgent.token(20)
            registerCseq = 0
            setRegistration(.registering)
            loop = Task { [weak self] in
                await self?.keepRegistered(account)
            }
        } else if registration.value != .registered {
            retryNow.complete(())
        }
        while registration.value == .registering, !Task.isCancelled {
            let settled = SipSignal<Void>()
            registrationWaiters.append(settled)
            _ = await settled.wait(on: clock)
            registrationWaiters.removeAll { $0 === settled }
        }
        return !Task.isCancelled && registration.value == .registered
    }

    func unregister() async {
        let registered = registration.value == .registered
        loop?.cancel()
        loop = nil
        if let account, registered, link != nil {
            _ = await sendRegister(account, expires: 0)
            // Somebody registered again while the server was answering: that one stays.
            guard loop == nil else { return }
        }
        stopRegistering()
        setRegistration(.idle)
    }

    /// The phone moved to another network: whatever the old socket says, it is dead.
    func networkChanged() {
        guard loop != nil else { return }
        log("SIP: network changed")
        if let link {
            link.opened.complete(false)
            link.closed.complete(())
            link.channel.close()
        }
        retryNow.complete(())
    }

    func invite(callId: String, sipUri: String) {
        guard !call.value.isActive else { return }
        // The intent exists already, so "not registered after all" has to be said out loud.
        guard registration.value == .registered else {
            resetButtons()
            call.send(.ended(callId: callId, reason: .failed))
            return
        }
        call.send(.dialing(callId: callId))
        Task { await placeCall(callId: callId, sipUri: sipUri) }
    }

    func hangUp() {
        guard let callId = call.value.activeCallId else {
            resetButtons()
            return
        }
        if let dialog = dialogs.values.first(where: { $0.callId == callId }) { leave(dialog) }
        ended(callId, .localHangup)
    }

    func ring(callId: String) {
        guard call.value == .offered(callId: callId), let dialog = unanswered(callId),
              let invite = dialog.invite else { return }
        respond(invite, 180, "Ringing", tag: dialog.localTag)
        // The caller's own limit comes first, as a CANCEL; this only catches one that never came.
        startTimer(dialog, Limit.ringing) { [weak self] in self?.drop(dialog, .noAnswer) }
        call.send(.incoming(callId: callId))
    }

    func turnAway(callId: String) {
        guard let dialog = unanswered(callId) else { return }
        if call.value == .offered(callId: callId) {
            drop(dialog, .failed)
        } else if call.value == .incoming(callId: callId) {
            drop(dialog, .noAnswer)
        }   // otherwise it has just been accepted here
    }

    func answer() {
        guard case .incoming(let callId) = call.value, let dialog = unanswered(callId) else { return }
        call.send(.answering(callId: callId))
        Task { await accept(dialog) }
    }

    private func unanswered(_ callId: String) -> Dialog? {
        dialogs.values.first { $0.callId == callId && $0.isIncoming && !$0.confirmed && !$0.over }
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        current?.media?.setMuted(muted)
    }

    func setSpeaker(_ on: Bool) {
        isSpeakerOn = on
        current?.media?.setSpeaker(on)
    }

    private func resetButtons() {
        isMuted = false
        isSpeakerOn = false
    }

    // MARK: - Registration

    private enum Registered { case yes, refused, noLink }

    private func isCurrent(_ other: SipAccount) -> Bool {
        guard let account else { return false }
        return account.username == other.username && account.password == other.password
            && account.domain == other.domain && account.registrar == other.registrar
            && account.registrationExpiresSeconds == other.registrationExpiresSeconds
    }

    private func setRegistration(_ value: SipRegistration) {
        if registration.value != value { registration.send(value) }
        if value != .registering {
            registrationWaiters.forEach { $0.complete(()) }
        }
    }

    /// Cancelled means replaced or stopped: from then on this must not touch the shared state.
    private func keepRegistered(_ account: SipAccount) async {
        var failures = 0
        while !Task.isCancelled {
            setRegistration(.registering)
            retryNow = SipSignal<Void>()
            if let link = await connect(account.registrar) {
                while true {
                    let (result, seconds) = await sendRegister(account, expires: account.registrationExpiresSeconds)
                    guard !Task.isCancelled else { return }
                    if result == .refused {
                        linkLost(link)
                        loop = nil
                        setRegistration(.failed)
                        return
                    }
                    if result == .noLink { break }
                    failures = 0
                    current?.lost?.cancel()
                    current?.lost = nil
                    setRegistration(.registered)
                    let closed: Void? = await link.closed.wait(SipUserAgent.refreshAfter(seconds), on: clock)
                    guard !Task.isCancelled else { return }
                    if closed != nil { break }
                }
                setRegistration(.registering)
                linkLost(link)
            }
            guard !Task.isCancelled else { return }
            let pause = min(Limit.retry * Double(1 << min(failures, 5)), Limit.longestRetry)
            failures += 1
            _ = await retryNow.wait(pause + Double.random(in: 0..<0.5), on: clock)
        }
    }

    private func connect(_ url: URL) async -> Link? {
        let opened = SipSignal<Bool>()
        let closed = SipSignal<Void>()
        let socket = channels.open(url) { [weak self] event in
            switch event {
            case .opened:
                opened.complete(true)
            case .message(let text):
                if let self, self.link?.closed === closed { self.receive(text) }
            case .closed:
                opened.complete(false)
                closed.complete(())
            }
        }
        guard let channel = socket else {
            log("SIP: the registrar address cannot be used")
            return nil
        }
        let next = Link(channel: channel, opened: opened, closed: closed)
        link = next
        let isOpen = await opened.wait(Limit.connect, on: clock)
        if isOpen == true, !Task.isCancelled { return next }
        if !Task.isCancelled { log("SIP: no connection to the registrar") }
        linkLost(next)
        return nil
    }

    /// The result, and how many seconds the server granted.
    private func sendRegister(_ account: SipAccount, expires: Int) async -> (Registered, Int) {
        var seconds = expires
        var authorization: SipHeader?
        let registrar = "sip:\(account.domain)"
        let aor = "sip:\(account.username)@\(account.domain)"
        let fromTag = SipUserAgent.token(10)
        for _ in 0..<Limit.registerTries {
            registerCseq += 1
            var headers = [
                via(),
                SipHeader("Max-Forwards", "70"),
                SipHeader("From", "<\(aor)>;tag=\(fromTag)"),
                SipHeader("To", "<\(aor)>"),
                SipHeader("Call-ID", registerCallId),
                SipHeader("CSeq", "\(registerCseq) REGISTER"),
                SipHeader("Contact", "<\(contactUri)>;expires=\(seconds)"),
                SipHeader("Expires", "\(seconds)"),
                SipHeader("Allow", SipUserAgent.allow),
                SipHeader("User-Agent", SipUserAgent.userAgent)
            ]
            if let authorization { headers.append(authorization) }
            let request = SipMessage.request("REGISTER", registrar, headers)
            guard let response = await transact(request) else { return (.noLink, 0) }

            if response.status < 300 { return (.yes, grantedSeconds(response, asked: seconds)) }
            if response.status == 401 || response.status == 407 {
                // Asked again after an answer: wrong password, unless only the nonce was old.
                guard let challenge = SipChallenge.from(response), authorization == nil || challenge.stale else {
                    return refused(response)
                }
                authorization = challenge.answer(username: account.username, password: account.password,
                                                 method: "REGISTER", uri: registrar, cnonce: SipUserAgent.token(12))
            } else if response.status == 423 {
                guard let least = response.header("Min-Expires").flatMap({ Int($0) }),
                      least > seconds, least <= 3_600 else { return refused(response) }
                seconds = least
            } else if response.status >= 500 || response.status == 408 {
                // "Not now" rather than "no": the loop tries again after a pause.
                return (.noLink, 0)
            } else {
                return refused(response)
            }
        }
        return (.refused, 0)
    }

    private func refused(_ response: SipMessage) -> (Registered, Int) {
        log("SIP: registration refused (\(response.status))")
        return (.refused, 0)
    }

    private func grantedSeconds(_ response: SipMessage, asked: Int) -> Int {
        let mine = response.headers("Contact").first { $0.contains(contactHost) }
        let granted = mine.flatMap { SipMessage.param($0, "expires") } ?? response.header("Expires")
        guard let seconds = granted.flatMap({ Int($0) }), seconds > 0 else { return asked }
        return seconds
    }

    private func stopRegistering() {
        loop?.cancel()
        loop = nil
        if let link { linkLost(link) }
        account = nil
    }

    private func linkLost(_ lost: Link) {
        let wasCurrent = link === lost
        if wasCurrent { link = nil }
        lost.channel.close()
        guard wasCurrent else { return }
        let waiting = Array(transactions.values)
        transactions.removeAll()
        waiting.forEach { $0.complete(nil) }
        for dialog in Array(dialogs.values) {
            if !dialog.confirmed || dialog.over {
                // Nobody is left to finish the handshake with. Never redialled.
                forget(dialog)
                ended(dialog.callId, .failed)
            } else {
                // An established call outlives a short gap: the sound does not use this socket.
                giveUp(dialog, after: Limit.reconnectGrace)
            }
        }
    }

    // MARK: - The call

    private func placeCall(callId: String, sipUri: String) async {
        guard call.value.activeCallId == callId else { return } // put down before anything was sent
        guard let account else {
            ended(callId, .failed)
            return
        }
        let dialog = Dialog(callId: callId, localUri: "sip:\(account.username)@\(account.domain)", remoteUri: sipUri)
        dialogs[dialog.sipCallId] = dialog
        current = dialog
        let made = await attempt { () async throws -> String in try await self.makeSound(for: dialog).offer() }
        guard !dialog.over else { return }
        guard let offer = made, link != nil else {
            drop(dialog, .failed)
            return
        }
        sendInvite(dialog, sdp: offer, authorization: nil)
    }

    private func makeSound(for dialog: Dialog) throws -> CallMedia {
        // The call before may still be saying goodbye; it must not take the sound from this one.
        for old in dialogs.values where old.over { old.media?.close() }
        let sound = try media.create { [weak self, weak dialog] connected in
            if let self, let dialog { self.onMediaPath(dialog, connected: connected) }
        }
        dialog.media = sound
        if isMuted { sound.setMuted(true) }
        if isSpeakerOn { sound.setSpeaker(true) }
        return sound
    }

    /// A new INVITE: kept silent, with nothing but 100 to the caller, until `ring` or `turnAway`.
    private func onCalled(_ request: SipMessage) {
        let callId = request.header("X-GeoGo-Call-Id")?.trimmingCharacters(in: .whitespaces) ?? ""
        guard SipUserAgent.isCallId(callId), request.hasBody else {
            log("SIP: incoming call without a call id or an offer")
            respond(request, 480, "Temporarily Unavailable")
            return
        }
        guard !call.value.isActive, current == nil else {
            respond(request, 486, "Busy Here")
            return
        }
        let dialog = Dialog(callId: callId, localUri: SipMessage.uriOf(request.header("To") ?? ""),
                            remoteUri: SipMessage.uriOf(request.header("From") ?? ""),
                            incomingSipCallId: request.callId)
        dialog.remoteTag = request.fromTag
        if let contact = request.header("Contact") { dialog.remoteTarget = SipMessage.uriOf(contact) }
        dialog.routes = request.headers("Record-Route")
        dialog.invite = request
        dialogs[dialog.sipCallId] = dialog
        current = dialog
        respond(request, 100, "Trying")
        startTimer(dialog, Limit.check) { [weak self] in self?.drop(dialog, .failed) }
        call.send(.offered(callId: callId))
    }

    private func accept(_ dialog: Dialog) async {
        guard !dialog.over, let invite = dialog.invite else { return }
        dialog.timer?.cancel()
        let made = await attempt { () async throws -> String in
            try await self.makeSound(for: dialog).answer(invite.body)
        }
        guard !dialog.over else { return }   // the caller gave up meanwhile
        guard let sdp = made, link != nil else {
            drop(dialog, .failed)
            return
        }
        dialog.confirmed = true
        startTimer(dialog, Limit.transaction) { [weak self] in self?.drop(dialog, .failed) }
        respond(invite, 200, "OK", sdp: sdp, tag: dialog.localTag)
    }

    /// The caller has our answer: the conversation begins.
    private func onAck(_ dialog: Dialog) {
        guard !dialog.established else { return }
        dialog.timer?.cancel()
        establish(dialog)
    }

    /// The server tells the caller of the answer some seconds after it was given, while the sound comes
    /// up on both phones together. So the talking time counts from the sound, or the two would differ.
    private func establish(_ dialog: Dialog) {
        dialog.established = true
        if dialog.hasSound {
            startTalking(dialog)
        } else {
            _ = clock.after(Limit.soundWait) { [weak self] in self?.startTalking(dialog) }
        }
    }

    private func startTalking(_ dialog: Dialog) {
        if case .connected = call.value { return }
        guard !dialog.over, call.value.activeCallId == dialog.callId else { return }
        call.send(.connected(callId: dialog.callId, connectedAt: clock.now))
    }

    private func onCancel(_ request: SipMessage) {
        guard let dialog = dialogs[request.callId], dialog.isIncoming, !dialog.confirmed, !dialog.over,
              let invite = dialog.invite else {
            respond(request, 481, "Call Does Not Exist")
            return
        }
        respond(request, 200, "OK", tag: dialog.localTag)
        respond(invite, 487, "Request Terminated", tag: dialog.localTag)
        forget(dialog)
        ended(dialog.callId, .remoteHangup)
    }

    private func sendInvite(_ dialog: Dialog, sdp: String, authorization: SipHeader?) {
        dialog.cseq += 1
        var headers = [
            via(),
            SipHeader("Max-Forwards", "70"),
            SipHeader("From", "<\(dialog.localUri)>;tag=\(dialog.localTag)"),
            SipHeader("To", "<\(dialog.remoteUri)>"),
            SipHeader("Call-ID", dialog.sipCallId),
            SipHeader("CSeq", "\(dialog.cseq) INVITE"),
            SipHeader("Contact", "<\(contactUri)>"),
            SipHeader("Allow", SipUserAgent.allow),
            SipHeader("User-Agent", SipUserAgent.userAgent)
        ]
        if let authorization { headers.append(authorization) }
        headers.append(SipHeader("Content-Type", "application/sdp"))
        let message = SipMessage.request("INVITE", dialog.remoteTarget, headers, body: sdp)
        dialog.invite = message
        startTimer(dialog, Limit.transaction) { [weak self] in self?.drop(dialog, .failed) }
        if !send(message) { drop(dialog, .failed) }
    }

    private func onInviteResponse(_ dialog: Dialog, _ response: SipMessage) {
        guard let invite = dialog.invite, response.cseqNumber == invite.cseqNumber else { return }
        if response.status < 200 {
            onProgress(dialog, response)
            return
        }
        if response.status < 300 {
            onAnswered(dialog, invite, response)
            return
        }
        send(ack(dialog, invite, response))
        if dialog.confirmed { return }
        if let challenge = SipChallenge.from(response), let account, !dialog.authenticated, !dialog.cancelRequested {
            dialog.authenticated = true
            let answer = challenge.answer(username: account.username, password: account.password,
                                          method: "INVITE", uri: dialog.remoteTarget, cnonce: SipUserAgent.token(12))
            sendInvite(dialog, sdp: invite.body, authorization: answer)
            return
        }
        log("SIP: call refused (\(response.status))")
        forget(dialog)
        ended(dialog.callId, endReason(response.status))
    }

    private func onProgress(_ dialog: Dialog, _ response: SipMessage) {
        if dialog.confirmed { return }
        let isFirst = !dialog.provisional
        dialog.provisional = true
        if dialog.cancelRequested {
            if isFirst { sendCancel(dialog) }
            return
        }
        // The server's own limit comes first; this only catches a far end gone silent.
        if isFirst { startTimer(dialog, Limit.ringing) { [weak self] in self?.drop(dialog, .noAnswer) } }
        if response.status == 100 { return }
        if call.value == .dialing(callId: dialog.callId) { call.send(.ringing(callId: dialog.callId)) }
        // A subscriber may have hung up just now.
        guard !dialog.over, !dialog.cancelRequested else { return }
        guard response.hasBody else {
            if dialog.answer == nil { dialog.media?.setRingback(true) }
            return
        }
        Task {
            let heard = await applyAnswer(dialog, response.body)
            if !dialog.over, !dialog.confirmed, !dialog.cancelRequested { dialog.media?.setRingback(!heard) }
        }
    }

    private func onAnswered(_ dialog: Dialog, _ invite: SipMessage, _ response: SipMessage) {
        let isRepeated = dialog.confirmed
        if !isRepeated {
            dialog.confirmed = true
            dialog.timer?.cancel()
            dialog.remoteTag = response.toTag
            if let contact = response.header("Contact") { dialog.remoteTarget = SipMessage.uriOf(contact) }
            dialog.routes = Array(response.headers("Record-Route").reversed())
        }
        send(inDialog(dialog, "ACK", cseq: invite.cseqNumber))
        if isRepeated { return }
        // Put down while the answer was on its way: CANCEL came too late, so it is a BYE.
        if dialog.cancelRequested {
            sendBye(dialog)
            return
        }
        dialog.media?.setRingback(false)
        Task {
            let heard = await applyAnswer(dialog, response.body)
            guard !dialog.over else { return }
            guard heard else {
                drop(dialog, .failed)
                return
            }
            establish(dialog)
        }
    }

    /// Early media (183) and the 200 carry the same answer; only the first one that works is applied.
    private func applyAnswer(_ dialog: Dialog, _ sdp: String) async -> Bool {
        if let earlier = dialog.answer, await earlier.value { return true }
        guard !dialog.over, let media = dialog.media else { return false }
        let answer: Task<Bool, Never> = Task {
            let applied: Void? = await attempt { try await media.accept(sdp) }
            return applied != nil
        }
        dialog.answer = answer
        let worked = await answer.value
        if !worked, dialog.answer == answer { dialog.answer = nil }
        return worked
    }

    private func endReason(_ status: Int) -> SipEndReason {
        switch status {
        case 486, 600, 603: return .busy
        case 408, 480, 487: return .noAnswer
        default: return .failed
        }
    }

    private func onReinvite(_ dialog: Dialog, _ request: SipMessage) async {
        var sdp: String?
        if let media = dialog.media {
            if request.hasBody {
                sdp = await attempt { try await media.answer(request.body) }
            } else {
                sdp = media.localDescription
            }
        }
        if dialog.over { return }
        if let contact = request.header("Contact") { dialog.remoteTarget = SipMessage.uriOf(contact) }
        if let sdp {
            respond(request, 200, "OK", sdp: sdp)
        } else {
            respond(request, 488, "Not Acceptable Here")
        }
    }

    private func onMediaPath(_ dialog: Dialog, connected: Bool) {
        if dialog.over { return }
        if !connected {
            log("SIP: media path lost")
            giveUp(dialog, after: Limit.mediaGrace)
            return
        }
        if link != nil {
            dialog.lost?.cancel()
            dialog.lost = nil
        }
        dialog.hasSound = true
        if dialog.established { startTalking(dialog) }
        watchSound(dialog)
    }

    /// A few times only: enough to see sound flowing both ways for the 30 seconds guide R4 asks.
    private func watchSound(_ dialog: Dialog) {
        guard !dialog.isWatched else { return }
        dialog.isWatched = true
        for seconds in Limit.soundChecks {
            _ = clock.after(seconds) { [weak dialog] in
                guard let dialog, !dialog.over else { return }
                dialog.media?.logSound()
            }
        }
    }

    // MARK: - Ending
    // Subscribers of `call` run inside send(), so a call is wound down before its end is announced.

    private func giveUp(_ dialog: Dialog, after seconds: TimeInterval) {
        guard dialog.lost == nil else { return }
        dialog.lost = clock.after(seconds) { [weak self] in
            dialog.lost = nil
            self?.drop(dialog, .failed)
        }
    }

    private func drop(_ dialog: Dialog, _ reason: SipEndReason) {
        leave(dialog, declined: false)
        ended(dialog.callId, reason)
    }

    /// Our side is done with `dialog`: tells the server in whatever way its state still allows.
    private func leave(_ dialog: Dialog, declined: Bool = true) {
        if dialog.over || dialog.cancelRequested { return }
        if dialog.confirmed {
            sendBye(dialog)
            return
        }
        dialog.media?.close()
        if dialog.isIncoming, let invite = dialog.invite {
            if declined {
                respond(invite, 603, "Decline", tag: dialog.localTag)
            } else {
                respond(invite, 480, "Temporarily Unavailable", tag: dialog.localTag)
            }
            forget(dialog)
        } else if dialog.invite == nil {
            forget(dialog)
        } else {
            // CANCEL may only follow a provisional response; until one comes, it waits.
            dialog.cancelRequested = true
            if current === dialog { current = nil }
            if dialog.provisional {
                sendCancel(dialog)
            } else {
                startTimer(dialog, Limit.transaction) { [weak self] in self?.forget(dialog) }
            }
        }
    }

    private func sendCancel(_ dialog: Dialog) {
        guard let invite = dialog.invite else { return }
        startTimer(dialog, Limit.transaction) { [weak self] in self?.forget(dialog) }
        // Same branch, URI and number as the INVITE it cancels.
        send(SipMessage.request("CANCEL", invite.requestUri ?? dialog.remoteTarget, [
            SipHeader("Via", invite.header("Via") ?? ""),
            SipHeader("Max-Forwards", "70"),
            SipHeader("From", invite.header("From") ?? ""),
            SipHeader("To", invite.header("To") ?? ""),
            SipHeader("Call-ID", dialog.sipCallId),
            SipHeader("CSeq", "\(invite.cseqNumber) CANCEL"),
            SipHeader("User-Agent", SipUserAgent.userAgent)
        ]))
    }

    /// The sound stays up, muted, until the server has answered: once it stops arriving, the server
    /// waits up to five seconds before it looks at the BYE, and the other phone goes on meanwhile.
    private func sendBye(_ dialog: Dialog) {
        dialog.over = true
        dialog.media?.setMuted(true)
        _ = clock.after(Limit.soundAfterBye) { dialog.media?.close() }
        dialog.lost?.cancel()
        if current === dialog { current = nil }
        dialog.cseq += 1
        let bye = inDialog(dialog, "BYE", cseq: dialog.cseq)
        dialog.bye = bye
        startTimer(dialog, Limit.transaction) { [weak self] in self?.forget(dialog) }
        if !send(bye) { forget(dialog) }
    }

    private func onByeResponse(_ dialog: Dialog, _ response: SipMessage) {
        guard let bye = dialog.bye, response.status >= 200, response.cseqNumber == bye.cseqNumber else { return }
        guard let challenge = SipChallenge.from(response), let account, bye.header(challenge.headerName) == nil else {
            forget(dialog)
            return
        }
        let answer = challenge.answer(username: account.username, password: account.password,
                                      method: "BYE", uri: dialog.remoteTarget, cnonce: SipUserAgent.token(12))
        dialog.cseq += 1
        let again = inDialog(dialog, "BYE", cseq: dialog.cseq, authorization: answer)
        dialog.bye = again
        send(again)
    }

    private func forget(_ dialog: Dialog) {
        dialog.over = true
        dialog.timer?.cancel()
        dialog.lost?.cancel()
        dialog.media?.close()
        dialogs[dialog.sipCallId] = nil
        if current === dialog { current = nil }
    }

    private func startTimer(_ dialog: Dialog, _ seconds: TimeInterval, _ then: @escaping @MainActor () -> Void) {
        dialog.timer?.cancel()
        dialog.timer = clock.after(seconds, then)
    }

    private func ended(_ callId: String, _ reason: SipEndReason) {
        guard call.value.activeCallId == callId else { return }
        resetButtons()
        call.send(.ended(callId: callId, reason: reason))
    }

    // MARK: - Messages

    private func receive(_ text: String) {
        guard let message = SipMessage.parse(text) else { return }
        log("SIP < \(message)")
        if message.isRequest {
            onRequest(message)
            return
        }
        if message.status >= 200, let branch = message.branch,
           let waiting = transactions.removeValue(forKey: branch) {
            waiting.complete(message)
            return
        }
        guard let dialog = dialogs[message.callId] else { return }
        switch message.cseqMethod {
        case "INVITE": onInviteResponse(dialog, message)
        case "BYE": onByeResponse(dialog, message)
        default: break
        }
    }

    private func onRequest(_ request: SipMessage) {
        var dialog = dialogs[request.callId]
        if let found = dialog, !found.confirmed || found.over { dialog = nil }
        switch request.method ?? "" {
        case "ACK":
            if let dialog, dialog.isIncoming { onAck(dialog) }
        case "INVITE":
            if let dialog {
                Task { await onReinvite(dialog, request) }
            } else if request.toTag != nil {
                respond(request, 481, "Call Does Not Exist")
            } else if dialogs[request.callId] == nil {   // otherwise the same INVITE once more
                onCalled(request)
            }
        case "BYE":
            guard let dialog else {
                respond(request, 481, "Call Does Not Exist")
                return
            }
            respond(request, 200, "OK")
            forget(dialog)
            ended(dialog.callId, .remoteHangup)
        case "CANCEL":
            onCancel(request)
        case "OPTIONS", "NOTIFY", "INFO":
            respond(request, 200, "OK")
        default:
            respond(request, 405, "Method Not Allowed")
        }
    }

    /// `tag` is our side of the dialog; every response to one incoming call must carry the same one.
    private func respond(_ request: SipMessage, _ status: Int, _ reason: String, sdp: String? = nil,
                         tag: String? = nil) {
        let asked = request.header("To") ?? ""
        let needsTag = request.toTag == nil && status > 100
        let to = needsTag ? "\(asked);tag=\(tag ?? SipUserAgent.token(10))" : asked
        var headers = request.headers("Via").map { SipHeader("Via", $0) }
        headers += request.headers("Record-Route").map { SipHeader("Record-Route", $0) }
        headers.append(SipHeader("From", request.header("From") ?? ""))
        headers.append(SipHeader("To", to))
        headers.append(SipHeader("Call-ID", request.callId))
        headers.append(SipHeader("CSeq", request.header("CSeq") ?? ""))
        if sdp != nil { headers.append(SipHeader("Contact", "<\(contactUri)>")) }
        headers.append(SipHeader("Allow", SipUserAgent.allow))
        headers.append(SipHeader("User-Agent", SipUserAgent.userAgent))
        if sdp != nil { headers.append(SipHeader("Content-Type", "application/sdp")) }
        send(SipMessage.response(status, reason, headers, body: sdp ?? ""))
    }

    private func inDialog(_ dialog: Dialog, _ method: String, cseq: Int, authorization: SipHeader? = nil) -> SipMessage {
        let remoteTag = dialog.remoteTag.map { ";tag=\($0)" } ?? ""
        var headers = [via(), SipHeader("Max-Forwards", "70")]
        headers += dialog.routes.map { SipHeader("Route", $0) }
        headers.append(SipHeader("From", "<\(dialog.localUri)>;tag=\(dialog.localTag)"))
        headers.append(SipHeader("To", "<\(dialog.remoteUri)>\(remoteTag)"))
        headers.append(SipHeader("Call-ID", dialog.sipCallId))
        headers.append(SipHeader("CSeq", "\(cseq) \(method)"))
        headers.append(SipHeader("User-Agent", SipUserAgent.userAgent))
        if let authorization { headers.append(authorization) }
        return SipMessage.request(method, dialog.remoteTarget, headers)
    }

    /// The ACK to a refusal belongs to the INVITE's own transaction: same branch, same number.
    private func ack(_ dialog: Dialog, _ invite: SipMessage, _ response: SipMessage) -> SipMessage {
        SipMessage.request("ACK", invite.requestUri ?? dialog.remoteTarget, [
            SipHeader("Via", invite.header("Via") ?? ""),
            SipHeader("Max-Forwards", "70"),
            SipHeader("From", invite.header("From") ?? ""),
            SipHeader("To", response.header("To") ?? invite.header("To") ?? ""),
            SipHeader("Call-ID", dialog.sipCallId),
            SipHeader("CSeq", "\(invite.cseqNumber) ACK")
        ])
    }

    /// The final response, or nil when none came: no link, too late, or this task was cancelled.
    private func transact(_ request: SipMessage) async -> SipMessage? {
        guard !Task.isCancelled, let branch = request.branch else { return nil }
        let response = SipSignal<SipMessage>()
        transactions[branch] = response
        defer { transactions[branch] = nil }
        guard send(request) else { return nil }
        return await response.wait(Limit.register, on: clock)
    }

    @discardableResult
    private func send(_ message: SipMessage) -> Bool {
        log("SIP > \(message)")
        return link?.channel.send(message.encode()) ?? false
    }

    /// `viaTransport` even though the link is always wss. On uz.geogo.io a proxy ends the TLS and hands
    /// FreeSWITCH plain WS, so a Via saying WSS gets no answer (2026-12-18). The R6 test server is the
    /// other way round: it answers only WSS (2026-12-21).
    private func via() -> SipHeader {
        SipHeader("Via", "SIP/2.0/\(viaTransport) \(contactHost);branch=z9hG4bK\(SipUserAgent.token(16));rport")
    }

    private var contactUri: String { "sip:\(contactUser)@\(contactHost);transport=ws" }

    /// Nil when `step` failed; a media failure is a state, not a crash.
    private func attempt<T>(_ step: @MainActor () async throws -> T) async -> T? {
        do {
            return try await step()
        } catch {
            log("SIP: media step failed (\(type(of: error)))")
            return nil
        }
    }

    // MARK: - Constants

    private enum Limit {
        static let registerTries = 4
        static let connect: TimeInterval = 8
        static let register: TimeInterval = 8
        static let transaction: TimeInterval = 32
        static let ringing: TimeInterval = 90
        /// For checking an incoming call with the server before it may ring.
        static let check: TimeInterval = 20
        static let retry: TimeInterval = 1
        static let longestRetry: TimeInterval = 30
        static let reconnectGrace: TimeInterval = 25
        static let mediaGrace: TimeInterval = 15
        static let soundWait: TimeInterval = 6
        static let soundAfterBye: TimeInterval = 1
        static let soundChecks: [TimeInterval] = [3, 15, 35]
    }

    private static let userAgent = "GeoGo"
    private static let allow = "INVITE, ACK, CANCEL, BYE, OPTIONS, NOTIFY, INFO"

    /// The server's own call id, a lower-case UUID. It goes into a web address later on.
    private static func isCallId(_ value: String) -> Bool {
        value == value.lowercased() && value.utf8.count == 36 && UUID(uuidString: value) != nil
    }

    nonisolated private static func token(_ length: Int) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        // Swift's default generator is the system's cryptographic one.
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
    }

    /// Well before the binding lapses, but never in a tight loop: 90 s for today's 120.
    private static func refreshAfter(_ expires: Int) -> TimeInterval {
        TimeInterval(max(expires > 60 ? expires - 30 : expires / 2, 10))
    }
}
