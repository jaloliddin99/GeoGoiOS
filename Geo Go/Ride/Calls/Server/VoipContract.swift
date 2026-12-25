import Foundation

/// Calls between the passenger and the driver of an order, as the backend's guide R6 describes them. It is a test
/// contract, so everything here returns nil for a shape it does not know.

/// Never printed: it carries the token, the SIP password and the TURN password.
struct VoipSessionGrant {
    let accessToken: String
    let expiresAtMs: Int64
    let sip: SipAccount
    let iceServers: [IceServer]
    let appToApp: Bool
    let incoming: Bool
}

struct VoipSessionRefresh {
    let expiresAtMs: Int64
    let sipCredentialsChanged: Bool
    let iceServers: [IceServer]
}

/// `sipUri` works once and is as good as a password.
struct CallIntent {
    let callId: String
    let sipUri: String
}

struct VoipCallStatus {
    enum State: String {
        case pending, checking, reserving, connecting, ringing, connected, ended, failed, expired
        case cleanupPending = "cleanup_pending"
        /// A state this build does not know: neither over nor ringing.
        case unknown

        var isTerminal: Bool { self == .ended || self == .failed || self == .expired }

        /// The INVITE may be here already while the state is still `reserving`; `ringing` follows our 180.
        var isOnItsWay: Bool { self == .reserving || self == .connecting || self == .ringing }
    }

    let callId: String
    let state: State
    var isIncoming = false
    var orderId: Int64?
    var expiresAtMs: Int64?

    /// Whether a call to this phone is still on its way. `serverNowMs` should come from the answer's `Date` header; the
    /// phone's own clock may be wrong.
    func mayRing(serverNowMs: Int64) -> Bool {
        guard isIncoming, state.isOnItsWay, let expiresAtMs else { return false }
        return expiresAtMs > serverNowMs
    }
}

/// The server's address with the `/v1/voip/app/...` paths of guide R6.
struct VoipEndpoints {
    /// Without a slash at the end.
    let base: String
    private let app: URL

    /// Nil for anything but a plain https address.
    init?(_ raw: String) {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.contains(where: { $0.isWhitespace }),
              let parts = URLComponents(string: base), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              let app = URL(string: base + "/v1/voip/app") else { return nil }
        self.base = base
        self.app = app
    }

    var bootstrap: URL { app.appendingPathComponent("bootstrap") }
    var sessions: URL { app.appendingPathComponent("sessions") }
    var session: URL { app.appendingPathComponent("session") }
    var refresh: URL { app.appendingPathComponent("sessions/refresh") }
    var callIntents: URL { app.appendingPathComponent("call-intents") }

    /// Nil unless `callId` is one of the server's: it goes into the path, so it is checked first.
    func call(_ callId: String) -> URL? {
        VoipContract.isValidCallId(callId) ? app.appendingPathComponent("calls/" + callId) : nil
    }
}

enum VoipContract {
    static let appId = "geogo-client"
    private static let maxTokenLength = 8192
    private static let lastSensibleMs: Int64 = 253_402_300_799_000   // the end of the year 9999
    /// The test server's answers while it is not open to phones (guide R6.7).
    private static let closed: Set<String> = ["R6_NOT_READY", "WINDOW_CLOSED", "ACCESS_UNAVAILABLE"]

    static func isValidDeviceId(_ value: String) -> Bool { matches("[A-Za-z0-9_-]{16,128}", value) }

    /// A lower-case UUID, whether it comes from HTTP or from `X-GeoGo-Call-Id` in an INVITE.
    static func isValidCallId(_ value: String) -> Bool {
        matches("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", value)
    }

    /// The order id travels as text. The server refuses any further field.
    static func callDriver(orderId: Int64) -> [String: String] {
        ["target": "driver", "orderId": String(orderId)]
    }

    // MARK: - Replies

    /// The one-time grant, unless it is for another app.
    static func grant(_ data: Data?) -> String? {
        guard let root = Fields(data), root.string("appId") == appId else { return nil }
        return opaqueToken(root.string("grant"))
    }

    static func session(_ data: Data?) -> VoipSessionGrant? {
        guard let root = Fields(data), let token = opaqueToken(root.string("accessToken")),
              let expiresAt = instantMs(root.values["expiresAt"]),
              let sip = sipAccount(root.object("sip")) else { return nil }
        let capabilities = root.object("capabilities")
        return VoipSessionGrant(accessToken: token, expiresAtMs: expiresAt, sip: sip, iceServers: iceServers(root),
                                appToApp: capabilities?.flag("appToApp") ?? false,
                                incoming: capabilities?.flag("incoming") ?? false)
    }

    static func refresh(_ data: Data?) -> VoipSessionRefresh? {
        guard let root = Fields(data), let expiresAt = instantMs(root.values["expiresAt"]) else { return nil }
        return VoipSessionRefresh(expiresAtMs: expiresAt, sipCredentialsChanged: root.flag("sipCredentialsChanged"),
                                  iceServers: iceServers(root))
    }

    /// Nil too when the server says the call may go on to an ordinary, paid phone call.
    static func intent(_ data: Data?) -> CallIntent? {
        guard let root = Fields(data), !root.flag("automaticPstn"),
              let callId = root.string("callId"), let sipUri = root.string("sipUri"),
              sipUri.hasPrefix("sip:") || sipUri.hasPrefix("sips:"),
              !sipUri.contains(where: { $0.isWhitespace }) else { return nil }
        return CallIntent(callId: callId, sipUri: sipUri)
    }

    static func call(_ data: Data?) -> VoipCallStatus? {
        guard let root = Fields(data), let callId = root.string("callId"), isValidCallId(callId),
              let state = root.string("state") else { return nil }
        let orderId = root.string("orderId").flatMap { Int64($0) } ?? 0
        return VoipCallStatus(
            callId: callId,
            state: VoipCallStatus.State(rawValue: state.lowercased()) ?? .unknown,
            isIncoming: root.string("direction") == "incoming",
            orderId: orderId > 0 ? orderId : nil,
            expiresAtMs: instantMs(root.values["expiresAt"])
        )
    }

    /// The code of a refusal; never a text meant for people, since it may end up in a log line.
    static func errorCode(_ data: Data?) -> String? {
        // The proxy in front of the test server leaves out the `error` object around its code.
        let root = Fields(data)
        return cleanCode((root?.object("error") ?? root)?.string("code"))
    }

    /// No calls for anybody until the server is opened again.
    static func isClosed(_ code: String?) -> Bool { closed.contains(code ?? "") }

    /// The server is still clearing up after an earlier call or session: nothing new until it has.
    static func isCleaningUp(_ code: String?) -> Bool { code == "REVOCATION_PENDING" || code == "cleanup_pending" }

    /// Whether the same request may work in a moment. Some 503s say that it will not.
    static func isTemporary(_ status: Int, _ code: String?) -> Bool {
        status == 429
            || (status == 503 && !isClosed(code) && !isCleaningUp(code))
    }

    /// Anything WebRTC would choke on is left out, so that a bad entry costs a way through the network
    /// and not the whole call: unknown schemes, and TURN without both of its credentials.
    private static func iceServers(_ root: Fields) -> [IceServer] {
        let entries = root.values["iceServers"] as? [Any] ?? []
        return entries.compactMap { raw -> IceServer? in
            guard let entry = raw as? [String: Any], let fields = Fields(entry) else { return nil }
            let username = fields.string("username")
            let credential = fields.string("credential")
            let urls = (entry["urls"] as? [Any] ?? []).compactMap { $0 as? String }.filter { url in
                let isKnown = url.hasPrefix("stun:") || url.hasPrefix("stuns:")
                    || (IceServer.isTurnUrl(url) && username != nil && credential != nil)
                return isKnown && !url.contains(where: { $0.isWhitespace })
            }
            return urls.isEmpty ? nil : IceServer(urls: urls, username: username, credential: credential)
        }
    }

    private static func sipAccount(_ sip: Fields?) -> SipAccount? {
        // Only `wss` has an implementation here. Anything else, plaintext `ws` included, is refused.
        guard let sip, sip.string("transport")?.lowercased() == "wss",
              let username = sip.string("username"), let password = sip.string("password"),
              let domain = sip.string("domain"), let registrar = registrarURL(sip.string("registrar")),
              let expires = sip.number("registrationExpires")?.intValue, expires > 0 else { return nil }
        return SipAccount(username: username, password: password, domain: domain, registrar: registrar,
                          registrationExpiresSeconds: expires)
    }

    private static func registrarURL(_ text: String?) -> URL? {
        guard let text, !text.contains(where: { $0.isWhitespace }),
              let parts = URLComponents(string: text), parts.scheme?.lowercased() == "wss",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return URL(string: text)
    }

    // MARK: - Time

    /// The `Date` header of an HTTP response.
    static func httpDateMs(_ text: String?) -> Int64? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text).map { Int64($0.timeIntervalSince1970 * 1000) }
    }

    /// ISO 8601 with `Z` or an offset, or a number of epoch seconds or milliseconds.
    static func instantMs(_ value: Any?) -> Int64? {
        if let number = Fields.numeric(value) {
            let amount = number.int64Value
            guard amount > 0 else { return nil }
            let milliseconds = amount < 100_000_000_000 ? amount * 1000 : amount
            return milliseconds <= lastSensibleMs ? milliseconds : nil
        }
        guard let text = value as? String else { return nil }
        return isoMs(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Written out because ISO8601DateFormatter has to be told beforehand whether there is a
    /// fraction, and the server may send anything from none to nanoseconds.
    private static func isoMs(_ text: String) -> Int64? {
        let pattern = #"\A([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]([0-9]{2}):([0-9]{2})"#
            + #"(?::([0-9]{2})(?:\.([0-9]{1,9}))?)?(?:[Zz]|([+-])([0-9]{2}):([0-9]{2}))\z"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func part(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        func number(_ index: Int) -> Int { part(index).flatMap { Int($0) } ?? 0 }

        let (year, month, day) = (number(1), number(2), number(3))
        let (hour, minute, second) = (number(4), number(5), number(6))
        let (offsetHours, offsetMinutes) = (number(9), number(10))
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = utc
        guard hour < 24, minute < 60, second < 60, offsetHours <= 18, offsetMinutes < 60,
              let midnight = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        // Calendar rolls 31 February over into March; such a date is refused instead.
        let back = calendar.dateComponents([.year, .month, .day], from: midnight)
        guard back.year == year, back.month == month, back.day == day else { return nil }

        let fraction = Int64(((part(7) ?? "") + "000").prefix(3)) ?? 0
        let offset = (offsetHours * 3600 + offsetMinutes * 60) * (part(8) == "-" ? -1 : 1)
        let seconds = Int64(midnight.timeIntervalSince1970) + Int64(hour * 3600 + minute * 60 + second - offset)
        let milliseconds = seconds * 1000 + fraction
        return milliseconds > 0 ? milliseconds : nil
    }

    // MARK: - Helpers

    private static func opaqueToken(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= maxTokenLength,
              !value.contains(where: { $0.isWhitespace }) else { return nil }
        return value
    }

    private static func cleanCode(_ value: String?) -> String? {
        guard let value, matches("[A-Za-z][A-Za-z0-9_]{1,63}", value) else { return nil }
        return value
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: "\\A(?:\(pattern))\\z", options: .regularExpression) != nil
    }

    /// A JSON object read field by field. Foundation turns 0 and 1 into Bool, and true into a
    /// number, when asked; a field of the wrong type must count as missing instead.
    private struct Fields {
        let values: [String: Any]

        init?(_ raw: Any?) {
            if let values = raw as? [String: Any] {
                self.values = values
                return
            }
            guard let data = (raw as? Data) ?? (raw as? String).map({ Data($0.utf8) }),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let values = object as? [String: Any] else { return nil }
            self.values = values
        }

        func has(_ name: String) -> Bool {
            guard let value = values[name] else { return false }
            return !(value is NSNull)
        }

        func object(_ name: String) -> Fields? {
            guard let nested = values[name] as? [String: Any] else { return nil }
            return Fields(nested)
        }

        func string(_ name: String) -> String? {
            guard let text = values[name] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }

        func number(_ name: String) -> NSNumber? { Fields.numeric(values[name]) }

        func flag(_ name: String) -> Bool {
            guard let value = values[name] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
            return value.boolValue
        }

        static func numeric(_ value: Any?) -> NSNumber? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number
        }
    }
}
