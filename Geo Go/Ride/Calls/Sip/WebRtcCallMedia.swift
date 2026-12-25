import AVFoundation
import Foundation
import WebRTC

enum CallMediaError: Error { case closed, timedOut, noConnection, noDescription, noRelay, noAddress }

/// libwebrtc, started on the first call and kept: starting it takes a noticeable moment.
/// `iceServers` is asked again for every call: its TURN credentials change with each refresh.
@MainActor
final class WebRtcCallMediaFactory: CallMediaFactory {
    private let clock: SipClock
    private let iceServers: @MainActor () -> [IceServer]
    private let relayTest: @MainActor () -> RelayTest
    private let log: (String) -> Void
    /// Not the plain `init()`: that one leaves `audioDeviceModule` empty, and `close()` needs it.
    private lazy var peers = RTCPeerConnectionFactory(
        audioDeviceModuleType: .platformDefault,
        bypassVoiceProcessing: false,
        encoderFactory: nil,
        decoderFactory: nil,
        audioProcessingModule: nil
    )

    init(clock: SipClock, iceServers: @escaping @MainActor () -> [IceServer],
         relayTest: @escaping @MainActor () -> RelayTest, log: @escaping (String) -> Void) {
        self.clock = clock
        self.iceServers = iceServers
        self.relayTest = relayTest
        self.log = log
    }

    func create(onPath: @escaping @MainActor (Bool) -> Void) throws -> CallMedia {
        let test = relayTest()
        let servers = test.pick(iceServers())
        log("ICE: mode \(test.rawValue), \(servers.count) servers, \(servers.filter(\.isTurn).count) TURN")
        guard test == .off || !servers.isEmpty else { throw CallMediaError.noRelay }
        return try WebRtcCallMedia(peers: peers, clock: clock, servers: servers, relayOnly: test != .off,
                                   log: log, onPath: onPath)
    }
}

/// Audio only. The STUN and TURN servers are exactly the ones the session gave (guide R4) and none are
/// made up: without any, the phone offers just its own addresses.
@MainActor
private final class WebRtcCallMedia: CallMedia {
    private static let gatheringSeconds: TimeInterval = 2
    private static let turnGatheringSeconds: TimeInterval = 6
    private static let relayGraceSeconds: TimeInterval = 0.5
    private static let stepSeconds: TimeInterval = 5

    private let peers: RTCPeerConnectionFactory
    private let clock: SipClock
    private let audio = CallAudioSession()
    private let gathered: SipSignal<Void>
    private let gatheringSeconds: TimeInterval
    private let relayOnly: Bool
    private let log: (String) -> Void
    /// The connection holds its delegate weakly.
    private let events: PeerEvents
    private let microphone: RTCAudioTrack
    private let peer: RTCPeerConnection
    private var isClosed = false
    private(set) var localDescription: String?

    init(peers: RTCPeerConnectionFactory, clock: SipClock, servers: [IceServer], relayOnly: Bool,
         log: @escaping (String) -> Void, onPath: @escaping @MainActor (Bool) -> Void) throws {
        let gathered = SipSignal<Void>()
        // A transport the network blocks would hold gathering up for many seconds, so once TURN has
        // given one address the others get only a moment more.
        let events = PeerEvents(
            onGathered: { gathered.complete(()) },
            onRelay: { _ = clock.after(WebRtcCallMedia.relayGraceSeconds) { gathered.complete(()) } },
            onPath: onPath,
            log: log
        )
        let configuration = RTCConfiguration()
        configuration.iceServers = servers.map { server in
            guard let username = server.username, let credential = server.credential else {
                return RTCIceServer(urlStrings: server.urls)
            }
            return RTCIceServer(urlStrings: server.urls, username: username, credential: credential)
        }
        configuration.iceTransportPolicy = relayOnly ? .relay : .all
        configuration.sdpSemantics = .unifiedPlan
        // Not max-bundle: it refuses an answer without a BUNDLE group, and FreeSWITCH sends none.
        configuration.rtcpMuxPolicy = .require
        configuration.tcpCandidatePolicy = .disabled
        configuration.continualGatheringPolicy = .gatherOnce
        guard let peer = peers.peerConnection(with: configuration, constraints: WebRtcCallMedia.noConstraints,
                                              delegate: events) else { throw CallMediaError.noConnection }
        // No constraints means WebRTC's defaults: echo cancellation, noise suppression and gain control on.
        let source = peers.audioSource(with: WebRtcCallMedia.noConstraints)
        let microphone = peers.audioTrack(with: source, trackId: "microphone")
        _ = peer.add(microphone, streamIds: ["call"])
        self.peers = peers
        self.clock = clock
        self.gathered = gathered
        self.gatheringSeconds = servers.contains(where: \.isTurn)
            ? WebRtcCallMedia.turnGatheringSeconds : WebRtcCallMedia.gatheringSeconds
        self.relayOnly = relayOnly
        self.log = log
        self.events = events
        self.microphone = microphone
        self.peer = peer
        audio.start()
    }

    func offer() async throws -> String {
        let peer = self.peer
        let made = try await step { done in
            peer.offer(for: WebRtcCallMedia.noConstraints, completionHandler: done)
        }
        guard let offer = made else { throw CallMediaError.noDescription }
        _ = try await step { done in
            peer.setLocalDescription(offer, completionHandler: { error in done(nil, error) })
        }
        return try await describeGathered()
    }

    func accept(_ answer: String) async throws {
        try await setRemote(RTCSessionDescription(type: .answer, sdp: answer))
    }

    func answer(_ offer: String) async throws -> String {
        let peer = self.peer
        try await setRemote(RTCSessionDescription(type: .offer, sdp: offer))
        let made = try await step { done in
            peer.answer(for: WebRtcCallMedia.noConstraints, completionHandler: done)
        }
        guard let answer = made else { throw CallMediaError.noDescription }
        _ = try await step { done in
            peer.setLocalDescription(answer, completionHandler: { error in done(nil, error) })
        }
        return try await describeGathered()
    }

    /// SIP has no later message for candidates, so they all have to be in the offer or the answer.
    private func describeGathered() async throws -> String {
        _ = await gathered.wait(gatheringSeconds, on: clock)
        let sdp = try describeLocal()
        let candidates = sdp.components(separatedBy: .newlines).filter { $0.hasPrefix("a=candidate:") }
        func count(_ type: String) -> Int { candidates.filter { $0.contains(" typ \(type)") }.count }
        log("ICE: offering host \(count("host")), srflx \(count("srflx")), relay \(count("relay"))")
        // Without one the server rings the operator and then answers 488.
        if candidates.isEmpty { throw CallMediaError.noAddress }
        if relayOnly && count("relay") == 0 { throw CallMediaError.noRelay }
        return sdp
    }

    func logSound() {
        guard !isClosed else { return }
        let log = self.log
        peer.statistics { report in
            let line = WebRtcCallMedia.summary(report)
            sipOnMain { log(line) }
        }
    }

    /// Types, states and counters only: an address or a key never gets into the log.
    nonisolated private static func summary(_ report: RTCStatisticsReport) -> String {
        let all = report.statistics
        func first(_ type: String) -> [String: NSObject] {
            all.values.first { $0.type == type && ($0.values["kind"] as? String ?? "audio") == "audio" }?.values ?? [:]
        }
        func linked(_ from: [String: NSObject], _ key: String) -> [String: NSObject] {
            (from[key] as? String).flatMap { all[$0] }?.values ?? [:]
        }
        func text(_ from: [String: NSObject], _ key: String) -> String { from[key].map { "\($0)" } ?? "-" }

        let transport = first("transport")
        let pair = linked(transport, "selectedCandidatePairId")
        let local = linked(pair, "localCandidateId")
        let sent = first("outbound-rtp")
        let way = text(local, local["relayProtocol"] == nil ? "protocol" : "relayProtocol")
        return "ICE: path \(text(local, "candidateType"))/\(way)"
            + " -> \(text(linked(pair, "remoteCandidateId"), "candidateType")), DTLS \(text(transport, "dtlsState")),"
            + " codec \(text(linked(sent, "codecId"), "mimeType")),"
            + " sent \(text(sent, "packetsSent")), received \(text(first("inbound-rtp"), "packetsReceived"))"
    }

    func setMuted(_ muted: Bool) {
        if !isClosed { microphone.isEnabled = !muted }
    }

    func setSpeaker(_ on: Bool) {
        if !isClosed { audio.setSpeaker(on) }
    }

    func setRingback(_ on: Bool) {
        if !isClosed { audio.setRingback(on) }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        // First, so that WebRTC has let go of the microphone before the session is given back.
        peer.close()
        // Closing only stops it for a call that was answered; otherwise the microphone would stay on.
        _ = peers.audioDeviceModule.stopRecording()
        audio.stop()
    }

    private static var noConstraints: RTCMediaConstraints {
        RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    }

    private func setRemote(_ description: RTCSessionDescription) async throws {
        let peer = self.peer
        _ = try await step { done in
            peer.setRemoteDescription(description, completionHandler: { error in done(nil, error) })
        }
    }

    private func describeLocal() throws -> String {
        guard !isClosed else { throw CallMediaError.closed }
        guard let sdp = peer.localDescription?.sdp else { throw CallMediaError.noDescription }
        localDescription = sdp
        return sdp
    }

    private typealias Done = (RTCSessionDescription?, Error?) -> Void

    /// One WebRTC operation. It answers on WebRTC's own thread, or never once the connection is closed.
    private func step(_ run: (@escaping Done) -> Void) async throws -> RTCSessionDescription? {
        guard !isClosed else { throw CallMediaError.closed }
        let result = SipSignal<(RTCSessionDescription?, Error?)>()
        run { description, error in
            sipOnMain { result.complete((description, error)) }
        }
        let finished = await result.wait(WebRtcCallMedia.stepSeconds, on: clock)
        guard !isClosed else { throw CallMediaError.closed }
        guard let outcome = finished else { throw CallMediaError.timedOut }
        if let error = outcome.1 { throw error }
        return outcome.0
    }
}

/// WebRTC calls this on its own thread.
private final class PeerEvents: NSObject, RTCPeerConnectionDelegate {
    private let onGathered: @MainActor () -> Void
    private let onRelay: @MainActor () -> Void
    private let onPath: @MainActor (Bool) -> Void
    private let log: (String) -> Void
    /// Touched only on WebRTC's thread.
    private var hasAddress = false

    init(onGathered: @escaping @MainActor () -> Void, onRelay: @escaping @MainActor () -> Void,
         onPath: @escaping @MainActor (Bool) -> Void, log: @escaping (String) -> Void) {
        self.onGathered = onGathered
        self.onRelay = onRelay
        self.onPath = onPath
        self.log = log
        super.init()
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        let onPath = self.onPath
        // "Disconnected" is a short gap WebRTC often recovers from; "failed" is its verdict.
        if newState == .connected {
            sipOnMain { onPath(true) }
        } else if newState == .failed {
            sipOnMain { onPath(false) }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        guard newState == .complete else { return }
        // Complete with nothing found is not an end: the networks may still be on their way.
        if hasAddress {
            sipOnMain(onGathered)
        } else {
            let log = self.log
            sipOnMain { log("ICE: no address yet") }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let log = self.log
        sipOnMain { log("ICE: connection state \(newState.rawValue)") }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        hasAddress = true
        if candidate.sdp.contains(" typ relay") { sipOnMain(onRelay) }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
}

/// The phone's side of a call's sound: the audio session, where the voice comes out, and the ringing
/// tone. Put back as it was by `stop()`, so that voice prompts play as before.
///
/// Nothing here may break a call: a phone that refuses a route keeps the one it has.
@MainActor
private final class CallAudioSession: NSObject {
    private let session = RTCAudioSession.sharedInstance()
    private var before: (category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                         options: AVAudioSession.CategoryOptions)?
    private var isActivated = false
    private var isSpeakerOn = false
    private var ringback: AVAudioPlayer?

    func start() {
        guard before == nil else { return }
        CallAudio.take()
        let system = AVAudioSession.sharedInstance()
        before = (system.category, system.mode, system.categoryOptions)
        // The shared object WebRTC itself applies when it opens the microphone, so the two agree.
        let wanted = RTCAudioSessionConfiguration.webRTC()
        wanted.category = AVAudioSession.Category.playAndRecord.rawValue
        wanted.mode = AVAudioSession.Mode.voiceChat.rawValue
        wanted.categoryOptions = [.allowBluetooth]
        session.add(self)
        session.lockForConfiguration()
        // Apart from the activation: WebRTC counts activations, and this may fail after one succeeded.
        try? session.setConfiguration(wanted)
        // Otherwise iOS keeps `CallHaptics` still for as long as the microphone is open.
        try? system.setAllowHapticsAndSystemSoundsDuringRecording(true)
        if !isSystemManaged { activate() }
        session.unlockForConfiguration()
    }

    /// The system activates the session of a call it shows itself; see `SystemCalls`.
    private var isSystemManaged: Bool { session.useManualAudio }

    private func activate() {
        do {
            try session.setActive(true)
            isActivated = true
        } catch {
            callLog("Call audio session was not activated")
        }
    }

    /// Off means the headset if one is connected, otherwise the earpiece.
    func setSpeaker(_ on: Bool) {
        isSpeakerOn = on
        applySpeaker()
    }

    func setRingback(_ on: Bool) {
        if !on {
            ringback?.stop()
            ringback = nil
        } else if ringback == nil {
            ringback = try? AVAudioPlayer(data: RingbackTone.wave)
            ringback?.numberOfLoops = -1
            ringback?.volume = 0.7
            ringback?.play()
        }
    }

    func stop() {
        guard let before else { return }
        self.before = nil
        setRingback(false)
        session.remove(self)
        session.lockForConfiguration()
        if isSpeakerOn { try? session.overrideOutputAudioPort(.none) }
        if isActivated { try? session.setActive(false) }
        session.unlockForConfiguration()
        isActivated = false
        try? AVAudioSession.sharedInstance().setCategory(before.category, mode: before.mode, options: before.options)
        CallAudio.release()
    }

    private func applySpeaker() {
        session.lockForConfiguration()
        try? session.overrideOutputAudioPort(isSpeakerOn ? .speaker : .none)
        session.unlockForConfiguration()
    }

    /// iOS drops the speaker override when the route changes by itself; the passenger's choice stands.
    fileprivate func routeChanged() {
        guard before != nil, isSpeakerOn else { return }
        let isOnSpeaker = session.currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
        if !isOnSpeaker { applySpeaker() }
    }

    /// A phone call or an alarm is over. WebRTC restarts its own sound; the rest is up to us.
    fileprivate func interruptionEnded() {
        guard before != nil else { return }
        if !isSystemManaged { try? AVAudioSession.sharedInstance().setActive(true) }
        if isSpeakerOn { applySpeaker() }
        ringback?.play()
    }
}

/// Called on whatever thread the system's notification came in on.
extension CallAudioSession: RTCAudioSessionDelegate {
    nonisolated func audioSessionDidEndInterruption(_ session: RTCAudioSession, shouldResumeSession: Bool) {
        sipOnMain { [weak self] in self?.interruptionEnded() }
    }

    nonisolated func audioSessionDidChangeRoute(_ session: RTCAudioSession, reason: AVAudioSession.RouteChangeReason,
                                                previousRoute: AVAudioSessionRouteDescription) {
        // Our own override is a route change too.
        guard reason != .override else { return }
        sipOnMain { [weak self] in self?.routeChanged() }
    }
}

/// The European "it is ringing" tone: 425 Hz, one second on, four off. Made here rather than shipped as a file.
private enum RingbackTone {
    static let wave: Data = {
        let rate = 8_000
        let toneSamples = rate
        let allSamples = rate * 5
        let fade = 80.0 // ten milliseconds, against clicks
        var samples = Data(capacity: allSamples * 2)
        for index in 0..<allSamples {
            var value = 0.0
            if index < toneSamples {
                let edge = min(Double(index), Double(toneSamples - index)) / fade
                value = sin(2 * Double.pi * 425 * Double(index) / Double(rate)) * 0.4 * min(edge, 1)
            }
            append(Int16(value * Double(Int16.max)), to: &samples)
        }
        var file = Data("RIFF".utf8)
        append(UInt32(36 + samples.count), to: &file)
        file.append(Data("WAVEfmt ".utf8))
        append(UInt32(16), to: &file)
        append(UInt16(1), to: &file) // PCM
        append(UInt16(1), to: &file) // mono
        append(UInt32(rate), to: &file)
        append(UInt32(rate * 2), to: &file)
        append(UInt16(2), to: &file)
        append(UInt16(16), to: &file)
        file.append(Data("data".utf8))
        append(UInt32(samples.count), to: &file)
        file.append(samples)
        return file
    }()

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
