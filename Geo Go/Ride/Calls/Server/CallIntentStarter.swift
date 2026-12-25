import Foundation

/// Turns one tap into at most one call intent. The key made for a tap is used again, with the same body, for every
/// repeat of that request, so the server can never open two calls for one tap. Nothing here calls anybody: the caller
/// sends exactly one INVITE for `ready`.
///
/// While the driver's app is not there yet, as just after an order was accepted, the same request is repeated for a
/// while. The server opens no call for it until the driver can be reached.
@MainActor
struct CallIntentStarter {
    enum Outcome {
        case ready(CallIntent)
        case refused(CallRefusal)
    }

    static let maxAttempts = 4
    static let firstPauseMs: Int64 = 500
    /// About half a minute.
    static let peerChecks = 12
    static let peerPauseMs: Int64 = 2_000

    let clock: VoipClock
    /// Nil when no usable session could be had. The argument asks for a new one, not the one in use.
    let bearer: @MainActor (_ forceNew: Bool) async -> String?
    /// Throws when no answer came.
    let post: @MainActor (_ bearer: String, _ key: String, _ fields: [String: String]) async throws -> VoipReply
    var newKey: () -> String = { UUID().uuidString.lowercased() }

    func start(orderId: Int64) async -> Outcome {
        guard orderId > 0 else { return .refused(.failed) }
        let key = newKey()
        let fields = VoipContract.callDriver(orderId: orderId)
        guard var token = await bearer(false) else { return .refused(.notConnected) }
        var isRenewed = false
        var refusal = CallRefusal.network
        var attempt = 0
        var peerChecks = 0
        while attempt < Self.maxAttempts {
            let reply = try? await post(token, key, fields)
            if reply?.status == 401, !isRenewed {
                isRenewed = true
                guard let fresh = await bearer(true) else { return .refused(.notConnected) }
                token = fresh
                continue
            }
            if reply?.status == 201 {
                guard let intent = VoipContract.intent(reply?.body) else { return .refused(.failed) }
                return .ready(intent)
            }
            refusal = Self.reason(reply)
            let isPeerMissing = refusal == .peerUnavailable && peerChecks < Self.peerChecks
            guard isPeerMissing || Self.isTemporary(reply) else { break }
            // Throws only when the passenger has given up on this call.
            do { try await clock.sleep(isPeerMissing ? Self.peerPauseMs : Self.firstPauseMs << Int64(attempt)) } catch { break }
            if isPeerMissing { peerChecks += 1 } else { attempt += 1 }
        }
        return .refused(refusal)
    }

    private static func reason(_ reply: VoipReply?) -> CallRefusal {
        guard let reply else { return .network }
        let code = VoipContract.errorCode(reply.body)
        switch reply.status {
        case 401: return .notConnected
        case 403: return .notAllowed
        // Any other 409: a call is going on already, and a second one is never opened next to it.
        case 409: return code == "PEER_UNAVAILABLE" ? .peerUnavailable : .callInProgress
        case 503: return VoipContract.isCleaningUp(code) ? .callInProgress : .tryLater
        case 429: return .tryLater
        default: return .failed
        }
    }

    private static func isTemporary(_ reply: VoipReply?) -> Bool {
        guard let reply else { return true }
        return VoipContract.isTemporary(reply.status, VoipContract.errorCode(reply.body))
    }
}
