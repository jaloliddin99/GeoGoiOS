import Foundation

/// The ways to open a profile that this app knows, by the names the server uses, in the order of the buttons.
enum SignupMethod: String, CaseIterable, Codable {
    case google, apple, facebook, telegram, whatsapp
    /// Business and Creator accounts only.
    case instagram
}

/// What the app can do about a refusal, which is all that the screens need to know.
enum SignupProblem {
    /// The request itself was wrong; only a new version of the app can help.
    case badRequest
    /// The server did not accept the App Check token.
    case appNotTrusted
    /// The app, or the road to the server, is not allowed.
    case notAllowed
    /// The profile session is over.
    case signedOut
    /// The attempt is used up or too old: a new one is needed.
    case startAgain
    /// The code from WhatsApp is wrong; it can be typed again.
    case wrongCode
    /// The phone account belongs to another profile. Nothing is moved by itself.
    case linkConflict
    case tooMany
    /// Switched off, or not working now.
    case unavailable
    case noConnection
}

/// `code` is the server's name for the error, or one of the app's own. It never holds a secret.
struct SignupFailure: Error {
    let problem: SignupProblem
    let code: String
    var http = 0
}

/// The passenger closed the page of the provider or said no there. Not an error.
struct SignupCancelled: Error {}

/// What the server offers now.
struct SignupOffer: Equatable {
    let methods: Set<SignupMethod>
    let canLinkPhone: Bool
}

/// One attempt, as the server opened it. Printing it shows nothing of `secret`, which stays in memory and goes to nobody
/// but the server.
final class SignupChallenge: CustomStringConvertible, CustomReflectable {
    /// The part a provider may see.
    struct Invitation {
        let attempt: String
        let nonce: String
        let authorizeUrl: String?
    }

    /// Nil for the link with the phone account.
    let method: SignupMethod?
    let secret: String
    let invitation: Invitation
    let lifetime: TimeInterval

    var id: String { invitation.attempt }

    init(method: SignupMethod?, secret: String, invitation: Invitation, lifetime: TimeInterval) {
        self.method = method
        self.secret = secret
        self.invitation = invitation
        self.lifetime = lifetime
    }

    var description: String { "SignupChallenge" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// What a provider gives to show who the passenger is.
enum SignupProof: CustomStringConvertible, CustomReflectable {
    case idToken(String)
    case code(String)
    case codeAndState(code: String, state: String)

    var description: String { "SignupProof" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The signed-in profile. `token` opens nothing but the signup server: no orders, calls or tracking.
struct SignupProfile: Codable, Equatable, CustomStringConvertible, CustomReflectable {
    let id: String
    let method: SignupMethod
    let token: String
    let expiresAt: Date
    let isNew: Bool
    var isPhoneLinked: Bool

    var description: String { "SignupProfile" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// The addresses of the signup server.
struct SignupAddress {
    /// Servers with real passengers. The backend's test server is a closed corner of the first.
    private static let testHost = "uz.geogo.io"
    private static let live: Set<String> = [testHost, "r6.geogo.io"]

    private let base: String

    /// Nil means that this build has no signup. Only https is accepted, and a live server only for the test mode, which
    /// sends nothing real.
    init?(_ address: String, isTest: Bool = false) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/v1/client/signup") { text.removeLast("/v1/client/signup".count) }
        guard let url = URLComponents(string: text), url.scheme?.lowercased() == "https",
              var host = url.host?.lowercased(), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, !Self.live.contains(host) || (isTest && host == Self.testHost) else { return nil }
        base = text
    }

    func url(_ route: String) -> URL? { URL(string: "\(base)/v1/client/signup/\(route)") }
}

/// The bodies and answers of the guide "GeoGo S1" (2026-12-25).
enum SignupContract {
    typealias Fields = [String: Any]

    /// `phone` is digits with the country code, and only for WhatsApp.
    static func startBody(_ method: SignupMethod, phone: String?) -> [String: String] {
        var body = ["provider": method.rawValue]
        if let phone { body["phone"] = "+" + phone }
        return body
    }

    static func finishBody(_ challenge: SignupChallenge, _ proof: SignupProof) -> [String: String] {
        var body = ["challengeId": challenge.id, "challengeSecret": challenge.secret]
        switch proof {
        case .idToken(let token): body["idToken"] = token
        case .code(let code): body["code"] = code
        case .codeAndState(let code, let state):
            body["code"] = code
            body["state"] = state
        }
        return body
    }

    static func offer(_ answer: Fields) -> SignupOffer? {
        guard let list = answer["providers"] as? [Any] else { return nil }
        let methods = list.compactMap { ($0 as? String).flatMap(SignupMethod.init) }
        return SignupOffer(methods: Set(methods), canLinkPhone: answer["hiveLinkEnabled"] as? Bool == true)
    }

    static func challenge(_ method: SignupMethod?, _ answer: Fields) -> SignupChallenge? {
        guard let id = text(answer["challengeId"]), let secret = text(answer["challengeSecret"]) else { return nil }
        return SignupChallenge(
            method: method,
            secret: secret,
            // A WhatsApp code needs no nonce, so its absence matters only to who uses it.
            invitation: .init(attempt: id, nonce: text(answer["nonce"]) ?? "", authorizeUrl: text(answer["authorizeUrl"])),
            lifetime: seconds(answer["expiresIn"]) ?? 180
        )
    }

    static func profile(_ method: SignupMethod, _ answer: Fields, now: Date) -> SignupProfile? {
        guard let id = text(answer["profileId"]), let token = text(answer["accessToken"]),
              let lifetime = seconds(answer["expiresIn"]) else { return nil }
        return SignupProfile(
            id: id,
            method: method,
            token: token,
            expiresAt: now.addingTimeInterval(lifetime),
            isNew: answer["created"] as? Bool == true,
            isPhoneLinked: answer["hiveLinked"] as? Bool == true
        )
    }

    /// The object in `body`; nil when it is something else, such as the page of a proxy.
    static func fields(_ body: Data) -> Fields? {
        (try? JSONSerialization.jsonObject(with: body)) as? Fields
    }

    /// The guide's table of errors. A name that is not in it is judged by the HTTP code.
    static func refusal(http: Int, _ answer: Fields?) -> SignupFailure {
        let name = text(answer?["error"]).flatMap { isErrorName($0) ? $0 : nil }
        let problem: SignupProblem = switch name {
        case "INVALID_REQUEST", "UNKNOWN_PROVIDER", "BODY_TOO_LARGE", "JSON_REQUIRED", "USE_TEST_NUMBER_ONLY": .badRequest
        case "INVALID_APP", "TEST_SESSION_REQUIRED": .appNotTrusted
        case "SESSION_REQUIRED": .signedOut
        case "CHALLENGE_INVALID", "PROOF_REPLAY", "ALREADY_USED", "TEST_PROOF_REQUIRED": .startAgain
        case "INVALID_PROOF": .wrongCode
        case "APP_NOT_ALLOWED", "PROXY_REQUIRED", "FORBIDDEN": .notAllowed
        case "LINK_CONFLICT": .linkConflict
        case "RATE_LIMIT": .tooMany
        case "PROVIDER_DISABLED", "PROVIDER_UNAVAILABLE", "HIVE_LINK_DISABLED", "UNAVAILABLE": .unavailable
        default:
            switch http {
            case 400, 413, 415: .badRequest
            case 403: .notAllowed
            case 409: .startAgain
            case 429: .tooMany
            default: .unavailable
            }
        }
        return SignupFailure(problem: problem, code: name ?? "HTTP_\(http)", http: http)
    }

    /// Names of errors go to the log, so nothing else may pass for one.
    private static func isErrorName(_ text: String) -> Bool {
        text.range(of: "^[A-Z][A-Z_]{2,40}$", options: .regularExpression) != nil
    }

    static func text(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func seconds(_ value: Any?) -> TimeInterval? {
        guard let number = value as? NSNumber, number.doubleValue > 0 else { return nil }
        return number.doubleValue
    }
}
