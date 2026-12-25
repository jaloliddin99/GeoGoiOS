import Foundation

/// The sound of one call: SDP in and out, microphone and speaker. The real one is `WebRtcCallMedia`;
/// `SipUserAgent` only ever sees this, so its whole state machine runs in tests without WebRTC.
///
/// Every async function throws when the description cannot be produced or applied.
@MainActor
protocol CallMedia: AnyObject {
    /// Our offer for a new call, ICE candidates included (SIP here has no trickle).
    func offer() async throws -> String

    /// The other side's answer to `offer()`.
    func accept(_ answer: String) async throws

    /// Our answer to the other side's offer: an incoming call, or a re-INVITE during any call.
    func answer(_ offer: String) async throws -> String

    /// What we last sent, for a re-INVITE that carries no offer of its own.
    var localDescription: String? { get }

    func setMuted(_ muted: Bool)
    func setSpeaker(_ on: Bool)

    /// The "it is ringing over there" tone, for when the network sends none of its own.
    func setRingback(_ on: Bool)

    /// Writes to the log which way the sound goes and whether it moves; no addresses.
    func logSound()

    /// Idempotent. Releases the microphone, the audio session and the peer connection.
    func close()
}

extension CallMedia {
    func logSound() {}
}

@MainActor
protocol CallMediaFactory: AnyObject {
    /// `onPath` reports the media path: true when audio can flow, false when ICE has given up.
    func create(onPath: @escaping @MainActor (Bool) -> Void) throws -> CallMedia
}
