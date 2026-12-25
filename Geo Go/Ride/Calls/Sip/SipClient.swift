import Combine
import Foundation

enum SipRegistration { case idle, registering, registered, failed }

enum SipEndReason { case localHangup, remoteHangup, busy, noAnswer, failed }

/// Not `Codable` or `CustomStringConvertible` on purpose: the password must never be printed or stored.
struct SipAccount {
    let username: String
    let password: String
    let domain: String
    /// A full `wss://` URL, always taken from the session and never inferred.
    let registrar: URL
    let registrationExpiresSeconds: Int
}

/// One entry of the session's `iceServers` (guide R4): where a call may find a way through the network.
/// The name and the password are there for TURN only, last as long as the session and are replaced
/// together by every refresh. Never print or store them.
struct IceServer: Equatable {
    let urls: [String]
    var username: String?
    var credential: String?

    var isTurn: Bool { urls.contains(where: IceServer.isTurnUrl) }

    static func isTurnUrl(_ url: String) -> Bool { url.hasPrefix("turn:") || url.hasPrefix("turns:") }
}

/// Guide R4, section 6: a test call forced through TURN, by any of its transports or by one alone.
/// Debug builds only; see `SipUserAgentLive.swift` for how to choose one.
enum RelayTest: String {
    case off = "OFF", any = "ANY", udp = "UDP", tcp = "TCP", tls = "TLS"

    /// What a call may use in this mode; empty means the test cannot be done.
    func pick(_ servers: [IceServer]) -> [IceServer] {
        if self == .off { return servers }
        return servers.compactMap { server in
            let urls = server.urls.filter(allows)
            return urls.isEmpty ? nil : IceServer(urls: urls, username: server.username, credential: server.credential)
        }
    }

    private func allows(_ url: String) -> Bool {
        switch self {
        case .off: return true
        case .any: return IceServer.isTurnUrl(url)
        case .udp: return url.hasPrefix("turn:") && !url.hasSuffix("transport=tcp")
        case .tcp: return url.hasPrefix("turn:") && url.hasSuffix("transport=tcp")
        case .tls: return url.hasPrefix("turns:")
        }
    }
}

enum SipCall: Equatable {
    case idle
    case dialing(callId: String)
    case ringing(callId: String)
    /// `connectedAt` is `ProcessInfo.processInfo.systemUptime` at SIP confirmation, the only moment
    /// a duration timer may start from. It is for display; the server's figures are authoritative.
    case connected(callId: String, connectedAt: TimeInterval)
    case ended(callId: String, reason: SipEndReason)
    /// Someone is calling this phone, which stays silent until the server confirms the call.
    case offered(callId: String)
    /// Ringing on this phone, waiting for its owner.
    case incoming(callId: String)
    /// The call was accepted here; the sound is being set up.
    case answering(callId: String)

    var activeCallId: String? {
        switch self {
        case .dialing(let id), .ringing(let id), .connected(let id, _): return id
        case .offered(let id), .incoming(let id), .answering(let id): return id
        case .idle, .ended: return nil
        }
    }

    var isActive: Bool { activeCallId != nil }
}

/// The whole of what the app needs from a SIP stack: one call at a time, in either direction. An
/// incoming call arrives as `.offered`; whoever owns the session checks it with the server and then
/// calls `ring` or `turnAway`, and only `answer` ever accepts it. `SipUserAgent` is the real one; `FakeSipClient` plays it in previews and tests.
@MainActor
protocol SipClient: AnyObject {
    /// Both replay their current value to a new subscriber and deliver on the main actor.
    var registration: CurrentValueSubject<SipRegistration, Never> { get }
    var call: CurrentValueSubject<SipCall, Never> { get }

    /// Registers `account`, replacing any earlier registration, and keeps it registered (lost
    /// connections included) until `unregister()`. True once registered. Must honour task cancellation.
    func register(_ account: SipAccount) async -> Bool
    func unregister() async

    /// Sends one INVITE to exactly `sipUri`. Ignored while a call is already active.
    func invite(callId: String, sipUri: String)
    /// Ends the call in progress, or declines the one that is ringing here.
    func hangUp()
    /// The offered call is genuine: tell the caller it rings. Ignored once it is gone.
    func ring(callId: String)
    /// The offered call must not ring, or the one ringing here has run out of time.
    func turnAway(callId: String)
    /// Accepts the call that is ringing here.
    func answer()
    func setMuted(_ muted: Bool)
    /// Loudspeaker instead of the earpiece.
    func setSpeaker(_ on: Bool)
}
