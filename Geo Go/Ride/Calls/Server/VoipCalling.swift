import Combine

/// Why a call did not start. None of them leads to another attempt by itself.
enum CallRefusal {
    /// Calls in the app are not for this passenger or this build: use the phone as before.
    case unavailable
    case microphoneDenied
    /// No session or no SIP registration could be had.
    case notConnected
    /// The server refused this call. The phone must not be offered as a way around it.
    case notAllowed
    /// The driver's app is not there to be called.
    case peerUnavailable
    case callInProgress, tryLater, network, failed
}

enum CallStart: Equatable {
    /// The one INVITE has been sent.
    case ready(callId: String)
    case refused(CallRefusal)
}

/// What the call screen needs: the calls themselves, whoever carries them.
@MainActor
protocol VoipCalling: AnyObject {
    var call: CurrentValueSubject<SipCall, Never> { get }
    /// One tap, at most one call. The microphone must be allowed already.
    func callDriver(orderId: Int64) async -> CallStart
    func hangUp()
    /// Accepts the call that is ringing here.
    func answer()
    func setMuted(_ muted: Bool)
    func setSpeaker(_ on: Bool)
    /// True once the server has closed the call. Until then nothing new may be started, by the app or by phone; false
    /// means it did not say so in time.
    func isOver(_ callId: String) async -> Bool
}
